import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/map_questions.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/services/translator.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/body_map/body_map_picker.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// What the "Where?" input is asked: one complaint, and where it is now.
class WhereRequest {
  const WhereRequest({
    required this.topic,
    required this.complaintKey,
    this.question,
    this.option,
    this.marks = const [],
  });

  final Topic topic;

  /// [ComplaintCounts.keyOf] of [topic]: "headache", "body:knee".
  final String complaintKey;

  /// The vetted "where" question for this complaint ("headache_where",
  /// "joint_side"), or null when it has none.
  final String? question;

  /// The answer kept now (an option id of [question]), or null.
  final String? option;

  /// Where on the map it was marked, if it was.
  final List<BodyMark> marks;
}

/// Where the user put it: an option of the vetted question (what the
/// patterns and the doctor's report read), and, from a map, a short
/// description in their language and the map's own marks.
class WhereAnswer {
  const WhereAnswer({this.option, this.description, this.marks = const []});

  /// An option id of [WhereRequest.question].
  final String? option;

  /// "Left temple, behind the left eye": what a map says it shows.
  final String? description;

  /// The places marked on the map, kept with the answer.
  final List<BodyMark> marks;
}

/// The "Where?" slot of an entry's pieces. Everything that asks where a
/// complaint is goes through [WhereInput.current], so a body or head map
/// can take the place of the chips by changing that one line.
abstract class WhereInput {
  const WhereInput();

  /// The input in use: the head and body map. [ChipWhereInput] is the
  /// plain alternative.
  static WhereInput current = const BodyMapWhereInput();

  /// Whether one tap answers (chips), or the marks are kept with Save
  /// (a map, where several places can be marked).
  bool get answersOnTap => true;

  /// Whether this input can say where [topic] is, also without a vetted
  /// question (a map can; the chips can't).
  bool canPlace(WhereRequest request) => request.question != null;

  /// The control inside the editor sheet. It calls [onChanged] with every
  /// change; the sheet stores the last one when the user saves.
  Widget build(
    BuildContext context,
    WhereRequest request,
    ValueChanged<WhereAnswer> onChanged,
  );

  /// A small picture of where it is, next to the piece's words; null for
  /// none.
  Widget? thumbnail(BuildContext context, WhereRequest request) => null;
}

/// Where it is on the 3D head and body map, for the questions the map
/// answers ([MapQuestions.uses]); the vetted chips for the others (a rash).
class BodyMapWhereInput extends WhereInput {
  const BodyMapWhereInput();

  static const ChipWhereInput _chips = ChipWhereInput();

  @override
  bool get answersOnTap => false;

  @override
  bool canPlace(WhereRequest request) =>
      MapQuestions.uses(request.question) || _chips.canPlace(request);

  @override
  Widget build(
    BuildContext context,
    WhereRequest request,
    ValueChanged<WhereAnswer> onChanged,
  ) {
    final id = request.question;
    if (!MapQuestions.uses(id)) {
      return _chips.build(context, request, onChanged);
    }
    final setup = MapQuestions.setupFor(id!, request.topic);
    return BodyMapPicker(
      key: const Key('where_map'),
      initialMarks: request.marks,
      zone: setup.zone,
      side: setup.side,
      yaw: setup.yaw,
      allowWholeBody: setup.zone?.id != 'head',
      layer: setup.layer,
      onChanged: (marks) => onChanged(
        WhereAnswer(
          option: MapQuestions.answerFor(id, marks),
          description: marks.isEmpty
              ? null
              : BodySpots.describeAll(marks, defaultTranslate),
          marks: marks,
        ),
      ),
    );
  }

  @override
  Widget? thumbnail(BuildContext context, WhereRequest request) =>
      request.marks.isEmpty
      ? null
      : BodyMapThumbnail(marks: request.marks, size: 40);
}

/// The vetted answers as chips ("Front",
/// "Temples or sides", "Behind the eyes"), large enough to tap.
class ChipWhereInput extends WhereInput {
  const ChipWhereInput();

  @override
  Widget build(
    BuildContext context,
    WhereRequest request,
    ValueChanged<WhereAnswer> onChanged,
  ) => _WhereChips(request: request, onChanged: onChanged);
}

class _WhereChips extends StatefulWidget {
  const _WhereChips({required this.request, required this.onChanged});

  final WhereRequest request;
  final ValueChanged<WhereAnswer> onChanged;

  @override
  State<_WhereChips> createState() => _WhereChipsState();
}

class _WhereChipsState extends State<_WhereChips> {
  late String? _picked = widget.request.option;

  @override
  Widget build(BuildContext context) {
    final q = SymptomDetails.byId(widget.request.question ?? '');
    if (q == null) return const SizedBox.shrink();
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        for (final o in q.options)
          ChoiceChip(
            key: Key('where_$o'),
            label: Text('detail.o.$o'.tr()),
            selected: _picked == o,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onSelected: (_) {
              setState(() => _picked = o);
              widget.onChanged(WhereAnswer(option: o));
            },
          ),
      ],
    );
  }
}
