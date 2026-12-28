import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/map_questions.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/patterns/quick_things.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:advice_log/services/translator.dart';
import 'package:advice_log/widgets/body_map/body_map_picker.dart';
import 'package:flutter/material.dart';

/// One of the app's questions about the entry, with answers to tap:
/// "Is your dizziness part of your POTS?", "Your back: did something
/// happen to it, or did it come on by itself?"
class ClarifyCard extends StatelessWidget {
  const ClarifyCard({
    super.key,
    required this.question,
    required this.onAnswer,
  });

  final ClarifyQuestion question;
  final ValueChanged<ClarifyAnswer> onAnswer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lang = context.locale.languageCode;
    final name = Clarifier.nameIn(question, lang, (k) => k.tr());
    final conditions = question.conditions;
    final (text, answers) = switch (question.kind) {
      ClarifyKind.condition => (
        conditions.length == 1
            ? 'clarify.condition_one'.tr(
                namedArgs: {'name': name, 'condition': conditions.first},
              )
            : 'clarify.condition_many'.tr(namedArgs: {'name': name}),
        <(ClarifyAnswer, String)>[
          for (final c in conditions)
            (
              ClarifyAnswer.partOf(c),
              'clarify.part_of'.tr(namedArgs: {'condition': c}),
            ),
          (ClarifyAnswer.notPartOf, 'clarify.not_part'.tr()),
          (ClarifyAnswer.notSure, 'clarify.not_sure'.tr()),
        ],
      ),
      ClarifyKind.cause => (
        'clarify.cause'.tr(namedArgs: {'name': name}),
        <(ClarifyAnswer, String)>[
          (ClarifyAnswer.happened, 'clarify.happened'.tr()),
          (ClarifyAnswer.byItself, 'clarify.by_itself'.tr()),
          (ClarifyAnswer.notSure, 'clarify.not_sure'.tr()),
        ],
      ),
      ClarifyKind.soreness => (
        'clarify.soreness'.tr(),
        <(ClarifyAnswer, String)>[
          (ClarifyAnswer.usualSoreness, 'clarify.usual_soreness'.tr()),
          (ClarifyAnswer.painOrInjury, 'clarify.pain_or_injury'.tr()),
          (ClarifyAnswer.notSure, 'clarify.not_sure'.tr()),
        ],
      ),
      ClarifyKind.alarmNow => (
        'safety2.ask_${question.what == 'breath' ? 'breath' : 'chest'}'.tr(),
        <(ClarifyAnswer, String)>[
          (ClarifyAnswer.alarmYes, 'safety2.now_yes'.tr()),
          (ClarifyAnswer.alarmNo, 'safety2.now_no'.tr()),
        ],
      ),
      ClarifyKind.addToList => (
        'questions.add_offer'.tr(),
        <(ClarifyAnswer, String)>[
          (ClarifyAnswer.addYes, 'questions.add_yes'.tr()),
          (ClarifyAnswer.addNo, 'questions.add_no'.tr()),
        ],
      ),
      ClarifyKind.dayThing => (
        (QuickThings.question(question.what ?? '')?.textKey ?? '').tr(),
        <(ClarifyAnswer, String)>[
          for (final o in question.options)
            (
              ClarifyAnswer.day(o),
              (QuickThings.question(question.what ?? '')?.answerKey(o) ?? o)
                  .tr(),
            ),
          (ClarifyAnswer.skip, 'detail.skip'.tr()),
        ],
      ),
      ClarifyKind.detail => (
        (SymptomDetails.byId(question.what ?? '') ??
                SymptomDetails.contextQuestion)
            .textKey(variant: question.variant)
            .tr(namedArgs: {'name': name}),
        <(ClarifyAnswer, String)>[
          for (final o in question.options)
            (ClarifyAnswer.detail(o), 'detail.o.$o'.tr()),
          (ClarifyAnswer.notSure, 'clarify.not_sure'.tr()),
          (ClarifyAnswer.skip, 'detail.skip'.tr()),
        ],
      ),
    };
    final ownWords =
        question.kind == ClarifyKind.detail &&
        question.what == DetailQuestion.context;
    final onMap =
        question.kind == ClarifyKind.detail && MapQuestions.uses(question.what);
    return Container(
      margin: EdgeInsets.only(
        bottom: AppSpacing.sm + 4,
        // The map takes the whole width.
        right: onMap ? 0 : 36,
      ),
      padding: const EdgeInsets.all(AppSpacing.md - 2),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (question.kind == ClarifyKind.alarmNow) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(defaultTranslate('safety2.ask_hint')),
          ],
          const SizedBox(height: AppSpacing.sm),
          if (onMap)
            _MapAnswer(question: question, onAnswer: onAnswer)
          else
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final (a, label) in answers)
                  if (ownWords && a == ClarifyAnswer.notSure) ...[
                    // "Something else…": the user's own words.
                    ActionChip(
                      key: const Key('detail_other'),
                      label: Text('detail.other'.tr()),
                      onPressed: () async {
                        final text = await _askOwnWords(context);
                        if (text != null && text.trim().isNotEmpty) {
                          onAnswer(
                            ClarifyAnswer.detail(
                              SymptomDetail.other,
                              text: text.trim(),
                            ),
                          );
                        }
                      },
                    ),
                    ActionChip(
                      label: Text(label),
                      onPressed: () => onAnswer(a),
                    ),
                  ] else
                    ActionChip(
                      label: Text(label),
                      onPressed: () => onAnswer(a),
                    ),
              ],
            ),
        ],
      ),
    );
  }
}

/// "What were you doing?" in the user's own words; null when cancelled.
Future<String?> _askOwnWords(BuildContext context) {
  final controller = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('detail.other_title'.tr()),
      content: TextField(
        key: const Key('detail_other_field'),
        controller: controller,
        autofocus: true,
        maxLength: 120,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: 'detail.other_hint'.tr()),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('detail.other_cancel'.tr()),
        ),
        FilledButton(
          key: const Key('detail_other_save'),
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: Text('detail.other_save'.tr()),
        ),
      ],
    ),
  );
}

/// A "where?" question answered on the head or body map: marks, then
/// Done; or "All over", "Not sure", "Skip" as before.
class _MapAnswer extends StatefulWidget {
  const _MapAnswer({required this.question, required this.onAnswer});

  final ClarifyQuestion question;
  final ValueChanged<ClarifyAnswer> onAnswer;

  @override
  State<_MapAnswer> createState() => _MapAnswerState();
}

class _MapAnswerState extends State<_MapAnswer> {
  List<BodyMark> _marks = const [];

  @override
  Widget build(BuildContext context) {
    final id = widget.question.what!;
    final setup = MapQuestions.setupFor(id, widget.question.topic);
    final allOver = setup.allOver;
    final answer = MapQuestions.answerFor(id, _marks);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BodyMapPicker(
          key: const Key('clarify_map'),
          zone: setup.zone,
          side: setup.side,
          yaw: setup.yaw,
          allowWholeBody: setup.zone?.id != 'head',
          layer: setup.layer,
          onChanged: (m) => setState(() => _marks = m),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton(
              key: const Key('map_done'),
              onPressed: answer == null
                  ? null
                  : () => widget.onAnswer(
                      ClarifyAnswer.detail(answer, marks: _marks),
                    ),
              child: Text('map.done'.tr()),
            ),
            if (allOver != null)
              ActionChip(
                key: const Key('map_all_over'),
                label: Text('detail.o.$allOver'.tr()),
                onPressed: () => widget.onAnswer(ClarifyAnswer.detail(allOver)),
              ),
            ActionChip(
              label: Text('clarify.not_sure'.tr()),
              onPressed: () => widget.onAnswer(ClarifyAnswer.notSure),
            ),
            ActionChip(
              label: Text('detail.skip'.tr()),
              onPressed: () => widget.onAnswer(ClarifyAnswer.skip),
            ),
          ],
        ),
      ],
    );
  }
}
