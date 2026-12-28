import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/services/what_helps.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

IconData _iconOf(HelpLine line) => switch (line.activityId) {
  null => Icons.medication_outlined,
  'sleep' => Icons.bedtime_outlined,
  'rest' => Icons.weekend_outlined,
  final id => Activity.fromId(id).icon,
};

/// One line of "What helps": "Headache after paracetamol: better or gone
/// within 4 hours, 7 of 9 times". [prefix] replaces the line's own start
/// ("Headache after it:" under the medicine itself).
class HelpLineRow extends StatelessWidget {
  const HelpLineRow({super.key, required this.line, this.prefix});

  final HelpLine line;
  final String? prefix;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(_iconOf(line), size: 18, color: scheme.primary),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: prefix ?? line.prefix,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(text: ' ${line.result}'),
                ],
              ),
              style: const TextStyle(height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

/// What the free version shows of "What helps": one line from the user's
/// own notes with its result blurred, and a calm way to Plus.
class HelpTeaser extends StatelessWidget {
  const HelpTeaser({
    super.key,
    required this.line,
    required this.onPlus,
    this.intro,
    this.prefix,
  });

  /// One line it would show: only what it is about is named, never the
  /// result, and nothing is blurred.
  final HelpLine line;
  final VoidCallback onPlus;
  final String? intro;

  /// Replaces the line's own start, as in [HelpLineRow].
  final String? prefix;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (intro case final text?)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              text,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(_iconOf(line), size: 18, color: scheme.primary),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                prefix ?? line.prefix,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        TextButton(onPressed: onPlus, child: Text('plans.see_plans'.tr())),
      ],
    );
  }
}
