import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/map_questions.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/entry_corrections.dart';
import 'package:advice_log/services/entry_pieces.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/patterns/quick_things.dart';
import 'package:advice_log/services/piece_edits.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/services/tag_labels.dart';
import 'package:advice_log/services/translator.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/where_input.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

// ------------------------------------------------------------------ words

/// "Mild", "Moderate", "Bad": how bad a 0–10 rating is, in words.
String severityWord(int n) =>
    'pieces.sev.${switch (n) {
          0 => 'none',
          <= 3 => 'mild',
          <= 6 => 'moderate',
          <= 8 => 'bad',
          _ => 'very_bad',
        }}'
        .tr();

/// The sand of pain on the receipt: never red, which stays for safety.
Color pieceSand(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFFB8A48F)
    : const Color(0xFF9C7B57);

/// The name of a complaint in a question: "your headache".
String pieceName(Topic t, String languageCode) =>
    Clarifier.nameOf(t, languageCode, (k) => k.tr());

/// The short title of a piece ("How bad", "Where") and its value
/// ("Moderate · 5", "Behind the eyes"); the value is null for an empty,
/// asked piece.
({String title, String? value}) pieceWords(EntryPiece p, String languageCode) {
  switch (p.kind) {
    case PieceKind.severity:
      return (
        title: 'pieces.t.severity'.tr(),
        value: p.severity == null
            ? null
            : '${severityWord(p.severity!)} · ${p.severity}',
      );
    case PieceKind.detail:
      final title = 'pieces.t.${detailTitleOf(p.question ?? '')}'.tr();
      if (p.value == null) return (title: title, value: null);
      if (p.marks.isNotEmpty) {
        // Where it was marked on the map, in words.
        final words = BodySpots.describeAll(p.marks, defaultTranslate);
        if (words.isNotEmpty) {
          return (
            title: title,
            value: words[0].toUpperCase() + words.substring(1),
          );
        }
      }
      return (
        title: title,
        value: p.value == 'other'
            ? '“${p.text ?? ''}”'
            : p.value == 'unsure'
            ? 'clarify.not_sure'.tr()
            : 'detail.o.${p.value}'.tr(),
      );
    case PieceKind.thing:
      if (p.thingKey case final k?) {
        final name = 'things.$k'.tr();
        return (
          title: 'pieces.t.day'.tr(),
          value: name.isEmpty ? k : name[0].toUpperCase() + name.substring(1),
        );
      }
      final kind = p.question ?? '';
      return (
        title: 'quick.t.$kind'.tr(),
        value: p.value == null ? null : 'quick.c.${p.value}'.tr(),
      );
    case PieceKind.medicine:
      return (title: 'pieces.t.medicine'.tr(), value: p.medicine ?? '');
    case PieceKind.activity:
      final name = p.activity!.labelKey.tr();
      return (
        title: 'pieces.t.activity'.tr(),
        value: p.minutes == null
            ? name
            : 'receipt.activity_minutes'.tr(
                namedArgs: {'name': name, 'minutes': '${p.minutes}'},
              ),
      );
    case PieceKind.reading:
      final r = p.reading!;
      final context = [
        if (r.time case final t?) 'readings2.time_${t.name}'.tr(),
        if (r.position case final pos?) 'readings2.position_${pos.name}'.tr(),
        if (r.arm case final a?) 'readings2.arm_$a'.tr(),
      ];
      return (
        title: 'readings.kind_${r.kind.name}'.tr(),
        value: [
          Readings.number(r, languageCode: languageCode),
          ...context,
        ].join(' · '),
      );
    case PieceKind.complaint:
      return (title: '', value: p.topic?.label((k) => k.tr()));
  }
}

/// The group a detail question's title belongs to: "where", "feel"…
String detailTitleOf(String question) => switch (question) {
  _ when EntryPieces.whereQuestions.contains(question) => 'where',
  'headache_feel' || 'belly_feel' || 'dizzy_feel' => 'feel',
  'headache_with' => 'with',
  'belly_meals' => 'meals',
  'joint_when' || 'dizzy_when' || 'fatigue_when' => 'bothers',
  'joint_swelling' => 'swelling',
  'cough_kind' => 'cough',
  'rash_itch' => 'itch',
  'time_of_day' => 'when',
  'started' => 'started',
  'lasts' => 'lasts',
  'context' => 'doing',
  _ => 'detail',
};

IconData pieceIcon(EntryPiece p) => switch (p.kind) {
  PieceKind.severity => Icons.speed,
  PieceKind.detail => switch (detailTitleOf(p.question ?? '')) {
    'where' => Icons.place_outlined,
    'when' || 'started' || 'lasts' => Icons.schedule,
    'doing' => Icons.directions_walk,
    'meals' => Icons.restaurant_outlined,
    _ => Icons.tune,
  },
  PieceKind.thing => switch (p.question) {
    'water' => Icons.water_drop_outlined,
    'sleep' => Icons.bedtime_outlined,
    'coffee' => Icons.coffee_outlined,
    'alcohol' => Icons.wine_bar_outlined,
    'meal' => Icons.restaurant_outlined,
    'stress' => Icons.bolt_outlined,
    'exercise' => Icons.directions_run,
    'screen' => Icons.phone_android,
    _ => Icons.wb_sunny_outlined,
  },
  PieceKind.medicine => Icons.medication_outlined,
  PieceKind.activity => p.activity?.icon ?? Icons.directions_run,
  PieceKind.reading => Icons.monitor_heart_outlined,
  PieceKind.complaint => p.topic?.domain.icon ?? Icons.healing_outlined,
};

/// The words of an add option in the "+ Add" menu.
String addLabel(AddOption o) => switch (o.kind) {
  PieceKind.severity => 'pieces.t.severity'.tr(),
  PieceKind.detail => 'pieces.add.${detailTitleOf(o.question ?? '')}'.tr(),
  PieceKind.thing => 'quick.t.${o.question}'.tr(),
  PieceKind.medicine => 'pieces.add.medicine'.tr(),
  PieceKind.activity => 'pieces.add.activity'.tr(),
  PieceKind.reading => 'pieces.add.reading'.tr(),
  PieceKind.complaint => 'pieces.add.complaint'.tr(),
};

// --------------------------------------------------------------- the sheet

/// Opens the control that fits [piece] (or, for [add], the piece to add)
/// and hands back the changes to store; null when closed without one. A
/// piece that is one of the app's questions answers with the question's
/// own answers, with "Skip".
Future<List<PieceEdit>?> showPieceEditor(
  BuildContext context, {
  EntryPiece? piece,
  AddOption? add,
  String? languageCode,
}) {
  final lang = languageCode ?? context.locale.languageCode;
  return showEditorSheet(context, _editorFor(piece, add, lang));
}

/// One of the piece controls ([SeverityEditor], [ActivityEditor]…) in a
/// bottom sheet; the changes it hands back, or null when closed.
Future<List<PieceEdit>?> showEditorSheet(BuildContext context, Widget editor) {
  return showModalBottomSheet<List<PieceEdit>>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.lg,
        ),
        child: editor,
      ),
    ),
  );
}

Widget _editorFor(EntryPiece? piece, AddOption? add, String lang) {
  final kind = piece?.kind ?? add!.kind;
  final topic = piece?.topic ?? add?.topic;
  switch (kind) {
    case PieceKind.severity:
      return SeverityEditor(
        topic: topic!,
        value: piece?.severity,
        asked: piece?.askSeverity ?? false,
        languageCode: lang,
      );
    case PieceKind.detail:
      return DetailEditor(
        topic: topic!,
        question: piece?.question ?? add!.question!,
        option: piece?.value,
        marks: piece?.marks ?? const [],
        ask: piece?.ask,
        languageCode: lang,
      );
    case PieceKind.thing:
      return ThingEditor(
        kind: piece?.question ?? add?.question,
        thingKey: piece?.thingKey,
        choice: piece?.value,
        ask: piece?.ask,
        existing: piece != null && piece.ask == null,
      );
    case PieceKind.medicine:
      return MedicineEditor(name: piece?.medicine);
    case PieceKind.activity:
      return ActivityEditor(
        activity: piece?.activity,
        minutes: piece?.minutes,
        existing: piece != null,
      );
    case PieceKind.reading:
      return ReadingEditor(reading: piece?.reading);
    case PieceKind.complaint:
      return const ComplaintPicker();
  }
}

/// A title and the controls under it, with Save and (for a piece that is
/// there) "Remove from this entry".
class _SheetBody extends StatelessWidget {
  const _SheetBody({
    required this.title,
    required this.children,
    this.onSave,
    this.onRemove,
    this.onSkip,
    this.saveKey = const Key('piece_save'),
    this.showSave = false,
  });

  final String title;
  final List<Widget> children;
  final VoidCallback? onSave;

  /// Show Save, greyed, also while there is nothing to save yet.
  final bool showSave;
  final VoidCallback? onRemove;
  final VoidCallback? onSkip;
  final Key saveKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: theme.textTheme.titleLarge),
        ),
        const SizedBox(height: AppSpacing.md),
        ...children,
        const SizedBox(height: AppSpacing.md),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (onRemove != null)
              TextButton.icon(
                key: const Key('piece_remove'),
                onPressed: onRemove,
                icon: const Icon(Icons.remove_circle_outline),
                label: Text('receipt.remove'.tr()),
              ),
            if (onSkip != null)
              TextButton(
                key: const Key('piece_skip'),
                onPressed: onSkip,
                child: Text('detail.skip'.tr()),
              ),
          ],
        ),
        if (onSave != null || showSave) ...[
          const SizedBox(height: AppSpacing.xs),
          FilledButton(
            key: saveKey,
            onPressed: onSave,
            child: Text('common.save'.tr()),
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------- severity

/// How bad, 0 to 10, with words: eleven stops large enough to tap, the
/// word for the one chosen above them. The colour is sand, and only
/// backs up the words and numbers.
class SeverityScale extends StatelessWidget {
  const SeverityScale({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final int? value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sand = pieceSand(context);
    final large = MediaQuery.textScalerOf(context).scale(10) > 15;
    Widget stop(int n) {
      final selected = value == n;
      return Semantics(
        button: true,
        selected: selected,
        label: '$n, ${severityWord(n)}',
        excludeSemantics: true,
        child: InkWell(
          key: Key('severity_$n'),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          onTap: () {
            HapticFeedback.selectionClick();
            onChanged(n);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            constraints: const BoxConstraints(minHeight: 48, minWidth: 44),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? sand.withValues(alpha: 0.28)
                  : Color.alphaBlend(
                      sand.withValues(alpha: 0.04 + n * 0.012),
                      scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                    ),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(
                color: selected ? sand : Colors.transparent,
                width: 2,
              ),
            ),
            child: Text(
              '$n',
              style: TextStyle(
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
          ),
        ),
      );
    }

    final word = value == null ? 'pieces.sev.pick'.tr() : severityWord(value!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            child: Text(
              value == null ? word : '$word · $value',
              key: ValueKey(value),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        LayoutBuilder(
          builder: (context, box) {
            const gap = 6.0;
            // One row when every stop is still a large target; otherwise
            // 0–5 over 6–10, each at least 44 wide.
            final one = (box.maxWidth - 10 * 3) / 11;
            if (!large && one >= 44) {
              return Row(
                children: [
                  for (var n = 0; n <= 10; n++) ...[
                    if (n > 0) const SizedBox(width: 3),
                    Expanded(child: stop(n)),
                  ],
                ],
              );
            }
            final width = ((box.maxWidth - 5 * gap) / 6).floorToDouble();
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (var n = 0; n <= 10; n++)
                  SizedBox(width: width < 44 ? 44 : width, child: stop(n)),
              ],
            );
          },
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          children: [
            Expanded(
              child: Text(
                'pieces.sev.none'.tr(),
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              ),
            ),
            Expanded(
              child: Text(
                'pieces.sev.very_bad'.tr(),
                textAlign: TextAlign.end,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class SeverityEditor extends StatefulWidget {
  const SeverityEditor({
    super.key,
    required this.topic,
    required this.value,
    required this.languageCode,
    this.asked = false,
  });

  final Topic topic;
  final int? value;
  final String languageCode;
  final bool asked;

  @override
  State<SeverityEditor> createState() => _SeverityEditorState();
}

class _SeverityEditorState extends State<SeverityEditor> {
  late int? _value = widget.value;

  @override
  Widget build(BuildContext context) => _SheetBody(
    title: 'pieces.q.severity'.tr(
      namedArgs: {'name': pieceName(widget.topic, widget.languageCode)},
    ),
    saveKey: const Key('receipt_save'),
    onSave: _value == null
        ? null
        : () => Navigator.pop(context, [SetSeverity(widget.topic, _value!)]),
    onSkip: widget.asked
        ? () => Navigator.pop(context, const [SkipSeverity()])
        : null,
    children: [
      SeverityScale(
        value: _value,
        onChanged: (v) => setState(() => _value = v),
      ),
    ],
  );
}

// ------------------------------------------------------------------ detail

/// One of the vetted questions about a complaint, its answers as chips (the
/// "Where?" slot for where it is). Asked ones get "Not sure" and "Skip";
/// "What were you doing?" also "Something else…" in the user's words.
class DetailEditor extends StatefulWidget {
  const DetailEditor({
    super.key,
    required this.topic,
    required this.question,
    required this.languageCode,
    this.option,
    this.marks = const [],
    this.ask,
  });

  final Topic topic;
  final String question;
  final String? option;

  /// Where on the map, when it was marked there.
  final List<BodyMark> marks;
  final ClarifyQuestion? ask;
  final String languageCode;

  @override
  State<DetailEditor> createState() => _DetailEditorState();
}

class _DetailEditorState extends State<DetailEditor> {
  late String? _option = widget.option;

  /// What the map says now, while the user marks it.
  WhereAnswer? _where;
  final TextEditingController _own = TextEditingController();
  bool _ownWords = false;

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  DetailQuestion get _q =>
      SymptomDetails.byId(widget.question) ?? SymptomDetails.contextQuestion;

  void _done(String option, {String? text, List<BodyMark> marks = const []}) {
    final ask = widget.ask;
    Navigator.pop(context, [
      if (ask != null)
        AnswerAsk(
          ask,
          option == SymptomDetail.unsure
              ? ClarifyAnswer.notSure
              : ClarifyAnswer.detail(option, text: text, marks: marks),
        )
      else
        SetDetail(
          widget.topic,
          widget.question,
          option,
          text: text,
          marks: marks,
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final q = _q;
    final name = pieceName(widget.topic, widget.languageCode);
    final title = q.id == DetailQuestion.context
        ? 'pieces.q.doing'.tr(namedArgs: {'name': name})
        : q.textKey().tr(namedArgs: {'name': name});
    final key = ComplaintCounts.keyOf(widget.topic);
    final where = EntryPieces.whereQuestions.contains(q.id);
    final input = WhereInput.current;
    // On the map several places can be marked: kept with Save.
    final onMap = where && !input.answersOnTap && MapQuestions.uses(q.id);
    final allOver = onMap
        ? MapQuestions.setupFor(q.id, widget.topic).allOver
        : null;
    final existing = widget.ask == null && widget.option != null;
    final options = q.options;
    return _SheetBody(
      title: title,
      onRemove: existing
          ? () => Navigator.pop(context, [
              RemoveDetail(widget.topic, widget.question),
            ])
          : null,
      onSkip: widget.ask == null
          ? null
          : () => Navigator.pop(context, [
              AnswerAsk(widget.ask!, ClarifyAnswer.skip),
            ]),
      onSave: _ownWords
          ? () {
              final t = _own.text.trim();
              if (t.isNotEmpty) _done(SymptomDetail.other, text: t);
            }
          : onMap
          ? (_where?.option == null
                ? null
                : () => _done(_where!.option!, marks: _where!.marks))
          : null,
      showSave: onMap,
      children: [
        if (where)
          input.build(
            context,
            WhereRequest(
              topic: widget.topic,
              complaintKey: key,
              question: q.id,
              option: _option,
              marks: widget.marks,
            ),
            (a) {
              if (onMap) {
                setState(() => _where = a);
              } else if (a.option != null) {
                _done(a.option!);
              }
            },
          )
        else
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final o in options)
                ChoiceChip(
                  key: Key('detail_$o'),
                  label: Text('detail.o.$o'.tr()),
                  selected: _option == o,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: (_) {
                    setState(() => _option = o);
                    _done(o);
                  },
                ),
            ],
          ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            if (allOver != null)
              ActionChip(
                key: const Key('map_all_over'),
                label: Text('detail.o.$allOver'.tr()),
                onPressed: () => _done(allOver),
              ),
            if (q.id == DetailQuestion.context)
              ActionChip(
                key: const Key('detail_other'),
                avatar: const Icon(Icons.edit_outlined, size: 18),
                label: Text('detail.other'.tr()),
                onPressed: () => setState(() => _ownWords = true),
              ),
            ActionChip(
              key: const Key('detail_unsure'),
              label: Text('clarify.not_sure'.tr()),
              onPressed: () => _done(SymptomDetail.unsure),
            ),
          ],
        ),
        if (_ownWords) ...[
          const SizedBox(height: AppSpacing.sm),
          TextField(
            key: const Key('detail_other_field'),
            controller: _own,
            autofocus: true,
            maxLength: 120,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: 'detail.other_hint'.tr()),
          ),
        ],
      ],
    );
  }
}

// ------------------------------------------------------------------ things

/// A thing of the day: its two choices ("Little water" / "Plenty of
/// water"), or, for one of the app's questions, that question's answers.
class ThingEditor extends StatelessWidget {
  const ThingEditor({
    super.key,
    this.kind,
    this.thingKey,
    this.choice,
    this.ask,
    this.existing = false,
  });

  final String? kind;
  final String? thingKey;
  final String? choice;
  final ClarifyQuestion? ask;
  final bool existing;

  @override
  Widget build(BuildContext context) {
    if (ask case final a?) {
      final q = QuickThings.question(a.what ?? '');
      return _SheetBody(
        title: (q?.textKey ?? '').tr(),
        onSkip: () =>
            Navigator.pop(context, [AnswerAsk(a, ClarifyAnswer.skip)]),
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final o in a.options)
                ActionChip(
                  key: Key('day_$o'),
                  label: Text((q?.answerKey(o) ?? o).tr()),
                  onPressed: () => Navigator.pop(context, [
                    AnswerAsk(a, ClarifyAnswer.day(o)),
                  ]),
                ),
            ],
          ),
        ],
      );
    }
    if (thingKey case final k?) {
      final name = 'things.$k'.tr();
      return _SheetBody(
        title: name.isEmpty ? k : name[0].toUpperCase() + name.substring(1),
        onRemove: () => Navigator.pop(context, [RemoveThing(thingKey: k)]),
        children: [Text('pieces.thing_read'.tr())],
      );
    }
    final quick = QuickThings.all.where((k) => k.id == kind).firstOrNull;
    if (quick == null) return const SizedBox.shrink();
    return _SheetBody(
      title: quick.labelKey.tr(),
      onRemove: existing
          ? () => Navigator.pop(context, [RemoveThing(kind: quick.id)])
          : null,
      children: [
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final c in quick.choices)
              ChoiceChip(
                key: Key('thing_${c.id}'),
                label: Text(c.labelKey.tr()),
                selected: choice == c.id,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onSelected: (_) =>
                    Navigator.pop(context, [SetThing(quick.id, c.id)]),
              ),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- medicine

/// A medicine taken: the user's own list first (marked as a dose), then
/// any name.
class MedicineEditor extends StatefulWidget {
  const MedicineEditor({super.key, this.name});

  /// The medicine on the entry now, or null to add one.
  final String? name;

  @override
  State<MedicineEditor> createState() => _MedicineEditorState();
}

class _MedicineEditorState extends State<MedicineEditor> {
  final TextEditingController _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  List<Medicine> get _mine => getIt.isRegistered<MedicineRepository>()
      ? getIt<MedicineRepository>().active
      : const [];

  @override
  Widget build(BuildContext context) {
    if (widget.name case final n?) {
      return _SheetBody(
        title: n,
        onRemove: () => Navigator.pop(context, [RemoveMedicine(n)]),
        children: [Text('pieces.medicine_taken'.tr())],
      );
    }
    final mine = _mine;
    void add() {
      final t = _name.text.trim();
      if (t.isNotEmpty) Navigator.pop(context, [AddMedicine(t)]);
    }

    return _SheetBody(
      title: 'pieces.q.medicine'.tr(),
      onSave: add,
      children: [
        if (mine.isNotEmpty) ...[
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final m in mine)
                ActionChip(
                  key: Key('med_${m.id}'),
                  avatar: const Icon(Icons.medication_outlined, size: 18),
                  label: Text(m.label),
                  onPressed: () => Navigator.pop(context, [
                    AddMedicine(m.name, medicineId: m.id),
                  ]),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        TextField(
          key: const Key('med_name'),
          controller: _name,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(labelText: 'pieces.medicine_other'.tr()),
          onSubmitted: (_) => add(),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- exercise

class ActivityEditor extends StatefulWidget {
  const ActivityEditor({
    super.key,
    this.activity,
    this.minutes,
    this.existing = false,
  });

  final Activity? activity;
  final int? minutes;
  final bool existing;

  static const List<int> minuteChoices = [10, 20, 30, 45, 60, 90];

  @override
  State<ActivityEditor> createState() => _ActivityEditorState();
}

class _ActivityEditorState extends State<ActivityEditor> {
  late Activity? _activity = widget.activity;
  late int? _minutes = widget.minutes;

  @override
  Widget build(BuildContext context) => _SheetBody(
    title: 'pieces.q.activity'.tr(),
    onRemove: widget.existing && widget.activity != null
        ? () => Navigator.pop(context, [RemoveActivity(widget.activity!)])
        : null,
    onSave: _activity == null
        ? null
        : () => Navigator.pop(context, [
            if (widget.activity != null && widget.activity != _activity)
              RemoveActivity(widget.activity!),
            SetActivity(_activity!, minutes: _minutes),
          ]),
    children: [
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          for (final a in Activity.values)
            ChoiceChip(
              key: Key('activity_${a.id}'),
              avatar: Icon(a.icon, size: 18),
              label: Text(a.labelKey.tr()),
              selected: _activity == a,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: (_) => setState(() => _activity = a),
            ),
        ],
      ),
      const SizedBox(height: AppSpacing.md),
      Text(
        'pieces.how_long'.tr(),
        style: Theme.of(context).textTheme.titleSmall,
      ),
      const SizedBox(height: AppSpacing.xs),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          for (final m in ActivityEditor.minuteChoices)
            ChoiceChip(
              key: Key('minutes_$m'),
              label: Text('pieces.minutes'.tr(namedArgs: {'n': '$m'})),
              selected: _minutes == m,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: (_) =>
                  setState(() => _minutes = _minutes == m ? null : m),
            ),
        ],
      ),
    ],
  );
}

// ---------------------------------------------------------------- readings

/// A reading: what it is, its number(s), and for blood pressure the arm,
/// the time and sitting or standing. Describes; never judges the number.
class ReadingEditor extends StatefulWidget {
  const ReadingEditor({super.key, this.reading});

  /// The reading on the entry now, or null to add one.
  final Reading? reading;

  @override
  State<ReadingEditor> createState() => _ReadingEditorState();
}

class _ReadingEditorState extends State<ReadingEditor> {
  late ReadingKind _kind = widget.reading?.kind ?? ReadingKind.bloodPressure;
  late final TextEditingController _value = TextEditingController(
    text: widget.reading == null ? '' : _plain(widget.reading!.value),
  );
  late final TextEditingController _lower = TextEditingController(
    text: widget.reading?.lower == null ? '' : _plain(widget.reading!.lower!),
  );
  late ReadingTime? _time = widget.reading?.time;
  late ReadingPosition? _position = widget.reading?.position;
  late String? _arm = widget.reading?.arm;

  static String _plain(double v) =>
      v == v.roundToDouble() ? '${v.round()}' : '$v';

  @override
  void dispose() {
    _value.dispose();
    _lower.dispose();
    super.dispose();
  }

  double? _parse(String s) => double.tryParse(s.trim().replaceAll(',', '.'));

  bool get _valid {
    final v = _parse(_value.text);
    if (v == null || v <= 0) return false;
    if (_kind == ReadingKind.bloodPressure) {
      final l = _parse(_lower.text);
      return l != null && l > 0 && l < v;
    }
    return true;
  }

  /// The same note a written very high blood pressure gets in the reply.
  bool get _veryHigh {
    if (_kind != ReadingKind.bloodPressure) return false;
    return GuidedAssistant.isVeryHighPressure(
      Reading(_kind, _parse(_value.text) ?? 0, lower: _parse(_lower.text)),
    );
  }

  void _save() {
    final r = widget.reading;
    final v = _parse(_value.text)!;
    final l = _kind == ReadingKind.bloodPressure ? _parse(_lower.text) : null;
    final same = r != null && r.kind == _kind && r.value == v && r.lower == l;
    Navigator.pop(context, [
      if (same)
        SetReadingContext(r, time: _time, position: _position, arm: _arm)
      else ...[
        ?(r == null ? null : RemoveReading(r)),
        AddReading(
          ReadingCorrection(
            _kind,
            v,
            lower: l,
            time: _time,
            position: _position,
            arm: _arm,
          ),
        ),
      ],
    ]);
  }

  Widget _chips<T>(
    String title,
    List<T> values,
    T? selected,
    String Function(T) label,
    ValueChanged<T?> onChanged,
  ) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.md),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final v in values)
              ChoiceChip(
                label: Text(label(v)),
                selected: selected == v,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onSelected: (_) => onChanged(selected == v ? null : v),
              ),
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final bp = _kind == ReadingKind.bloodPressure;
    final unit = switch (_kind) {
      ReadingKind.bloodPressure => 'mmHg',
      ReadingKind.pulse => 'pieces.unit_pulse'.tr(),
      ReadingKind.glucose => 'mmol/L',
      ReadingKind.temperature => '°C',
    };
    InputDecoration field(String label) =>
        InputDecoration(labelText: label, suffixText: unit);
    final formatters = [
      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
      LengthLimitingTextInputFormatter(5),
    ];
    return _SheetBody(
      title: widget.reading == null
          ? 'pieces.q.reading'.tr()
          : 'readings.kind_${_kind.name}'.tr(),
      onRemove: widget.reading == null
          ? null
          : () => Navigator.pop(context, [RemoveReading(widget.reading!)]),
      onSave: _valid ? _save : null,
      children: [
        if (widget.reading == null)
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final k in ReadingKind.values)
                ChoiceChip(
                  key: Key('reading_${k.name}'),
                  label: Text('readings.kind_${k.name}'.tr()),
                  selected: _kind == k,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: (_) => setState(() => _kind = k),
                ),
            ],
          ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('reading_value'),
                controller: _value,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: formatters,
                decoration: field(
                  bp ? 'readings2.legend_upper'.tr() : 'pieces.value'.tr(),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            if (bp) ...[
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: TextField(
                  key: const Key('reading_lower'),
                  controller: _lower,
                  keyboardType: TextInputType.number,
                  inputFormatters: formatters,
                  decoration: field('readings2.legend_lower'.tr()),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ],
        ),
        _chips<ReadingTime>(
          'pieces.when_measured'.tr(),
          ReadingTime.values,
          _time,
          (t) => 'pieces.time.${t.name}'.tr(),
          (v) => setState(() => _time = v),
        ),
        if (_veryHigh)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.md),
            child: Semantics(
              liveRegion: true,
              child: Text(
                'readings2.very_high_net'.tr(),
                key: const Key('reading_very_high'),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ),
        if (bp) ...[
          _chips<String>(
            'pieces.arm'.tr(),
            const ['left', 'right'],
            _arm,
            (a) => 'pieces.arm_$a'.tr(),
            (v) => setState(() => _arm = v),
          ),
          _chips<ReadingPosition>(
            'pieces.position'.tr(),
            ReadingPosition.values,
            _position,
            (p) => 'readings2.position_${p.name}'.tr(),
            (v) => setState(() => _position = v),
          ),
        ],
      ],
    );
  }
}

// -------------------------------------------------------------- complaints

/// Complaints most people log, as the built-in lists name them.
const List<Topic> commonComplaints = [
  Topic(HealthDomain.headache, 'Headache'),
  Topic(HealthDomain.pain, 'Back pain'),
  Topic(HealthDomain.pain, 'Knee pain'),
  Topic(HealthDomain.pain, 'Neck pain'),
  Topic(HealthDomain.pain, 'Shoulder pain'),
  Topic(HealthDomain.digestive, 'Stomach ache'),
  Topic(HealthDomain.digestive, 'Nausea'),
  Topic(HealthDomain.headache, 'Dizziness'),
  Topic(HealthDomain.sleep, 'Fatigue'),
  Topic(HealthDomain.respiratory, 'Cough'),
  Topic(HealthDomain.skin, 'Rash'),
  Topic(HealthDomain.mental, 'Anxiety'),
];

/// The complaints to offer: the user's own recent ones first (as they
/// were stored), then the common ones in [languageCode], each once.
List<Topic> complaintChoices(String languageCode, {DateTime? now}) {
  final since = (now ?? DateTime.now()).subtract(const Duration(days: 60));
  final seen = <String>{};
  final out = <Topic>[];
  List<Chat> chats;
  try {
    chats = Database.getAllChats();
  } on Object {
    chats = const [];
  }
  final recent = [
    for (final c in chats)
      if (c.createdAt.isAfter(since)) c,
  ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  for (final c in recent) {
    for (final t in c.topics) {
      if (!ComplaintCounts.isComplaint(t) || !SymptomDetails.asksAbout(t)) {
        continue;
      }
      if (seen.add(ComplaintCounts.keyOf(t))) out.add(t);
    }
  }
  for (final t in commonComplaints) {
    final local = Topic(t.domain, TagLabels.localize(t.tag, languageCode));
    if (seen.add(ComplaintCounts.keyOf(local))) out.add(local);
  }
  return out;
}

/// The complaint and details a pain marked on the body map ([marks],
/// read as [option] of "Where does it hurt?") is added as: named by its
/// place ("Knee pain", "Headache", "Stomach ache") with where it is, or
/// "Pain" with the marks where the place names nothing (the chest).
List<PieceEdit> painOnBody(
  String option,
  List<BodyMark> marks,
  String languageCode,
) {
  final pain = Topic(
    HealthDomain.pain,
    TagLabels.localize('Pain', languageCode),
  );
  final refined = MapQuestions.refined(pain, marks, languageCode);
  final t = refined ?? pain;
  return [
    AddComplaint(t),
    SetDetail(t, MapQuestions.painWhere, option, marks: marks),
    if (refined != null)
      for (final (q, a) in MapQuestions.implied(refined, marks))
        SetDetail(refined, q, a, marks: marks),
  ];
}

/// "What's bothering you?": where it hurts on the body first, then
/// recent complaints, then common ones, then the user's own words. Hands
/// back an [AddComplaint] (with where it is, when marked on the body).
class ComplaintPicker extends StatefulWidget {
  const ComplaintPicker({super.key});

  @override
  State<ComplaintPicker> createState() => _ComplaintPickerState();
}

class _ComplaintPickerState extends State<ComplaintPicker> {
  final TextEditingController _own = TextEditingController();
  bool _typing = false;

  /// The body map in place of the list: where it hurts names it.
  bool _onBody = false;
  WhereAnswer? _where;

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  Widget _body(BuildContext context, String lang) {
    final pain = Topic(HealthDomain.pain, TagLabels.localize('Pain', lang));
    final option = _where?.option;
    return _SheetBody(
      title: 'pieces.q.where_body'.tr(),
      showSave: true,
      onSave: option == null
          ? null
          : () =>
                Navigator.pop(context, painOnBody(option, _where!.marks, lang)),
      children: [
        WhereInput.current.build(
          context,
          WhereRequest(
            topic: pain,
            complaintKey: ComplaintCounts.keyOf(pain),
            question: MapQuestions.painWhere,
          ),
          (a) => setState(() => _where = a),
        ),
        const SizedBox(height: AppSpacing.sm),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const Key('complaint_list'),
            icon: const Icon(Icons.list, size: 18),
            label: Text('pieces.pick_from_list'.tr()),
            onPressed: () => setState(() {
              _onBody = false;
              _where = null;
            }),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.locale.languageCode;
    if (_onBody) return _body(context, lang);
    final choices = complaintChoices(lang);
    return _SheetBody(
      title: 'pieces.q.complaint'.tr(),
      onSave: _typing
          ? () {
              final t = _own.text.trim();
              if (t.isEmpty) return;
              Navigator.pop(context, [
                AddComplaint(Topic(HealthDomain.general, t)),
              ]);
            }
          : null,
      children: [
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            // A pain anywhere: straight to the body, the place names it.
            if (WhereInput.current.canPlace(
              WhereRequest(
                topic: const Topic(HealthDomain.pain, 'Pain'),
                complaintKey: 'body:pain',
                question: MapQuestions.painWhere,
              ),
            ))
              ActionChip(
                key: const Key('complaint_on_body'),
                avatar: const Icon(Icons.accessibility_new, size: 18),
                label: Text('pieces.on_body'.tr()),
                onPressed: () => setState(() => _onBody = true),
              ),
            for (final t in choices.take(14))
              ActionChip(
                key: Key('complaint_${ComplaintCounts.keyOf(t)}'),
                avatar: Icon(t.domain.icon, size: 18),
                label: Text(t.label((k) => k.tr())),
                onPressed: () => Navigator.pop(context, [AddComplaint(t)]),
              ),
            ActionChip(
              key: const Key('complaint_other'),
              avatar: const Icon(Icons.edit_outlined, size: 18),
              label: Text('detail.other'.tr()),
              onPressed: () => setState(() => _typing = true),
            ),
          ],
        ),
        if (_typing) ...[
          const SizedBox(height: AppSpacing.sm),
          TextField(
            key: const Key('complaint_own'),
            controller: _own,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: 'pieces.complaint_hint'.tr()),
          ),
        ],
      ],
    );
  }
}

/// "+ Add" for one complaint or the entry: the pieces that fit and are
/// still missing. Hands back the chosen option.
class AddGroup {
  const AddGroup(this.options, {this.title});

  /// What the options are about ("Headache"), when it needs saying.
  final String? title;
  final List<AddOption> options;
}

/// Shows [groups] of what can be added, each under its title.
Future<AddOption?> showAddMenu(
  BuildContext context, {
  required String title,
  required List<AddGroup> groups,
}) => showModalBottomSheet<AddOption>(
  context: context,
  showDragHandle: true,
  useSafeArea: true,
  isScrollControlled: true,
  builder: (context) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(
      AppSpacing.md,
      0,
      AppSpacing.md,
      AppSpacing.lg,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        for (final g in groups) ...[
          const SizedBox(height: AppSpacing.md),
          if (g.title case final t?) ...[
            Text(t, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: AppSpacing.sm),
          ],
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final o in g.options)
                ActionChip(
                  key: Key('add_${o.id}'),
                  avatar: Icon(
                    pieceIcon(
                      EntryPiece(
                        id: o.id,
                        kind: o.kind,
                        question: o.question,
                        topic: o.topic,
                      ),
                    ),
                    size: 18,
                  ),
                  label: Text(addLabel(o)),
                  onPressed: () => Navigator.pop(context, o),
                ),
            ],
          ),
        ],
      ],
    ),
  ),
);
