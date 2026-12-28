import 'package:advice_log/services/reading_lines.dart';
import 'package:flutter/material.dart';

String _capitalized(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// The readings of an entry or a reply, every one on its own line ("blood
/// pressure 138/86 (morning, sitting). Lower than your last."), as
/// [ReadingLines] builds them. Nothing when there are none.
class ReadingLinesView extends StatelessWidget {
  const ReadingLinesView({
    super.key,
    required this.lines,
    required this.languageCode,
    this.title,
  });

  final List<ReadingLine> lines;
  final String languageCode;
  final String? title;

  @override
  Widget build(BuildContext context) {
    if (lines.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final text = ReadingLines();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              title!,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2, right: 8),
                  child: Icon(
                    Icons.monitor_heart_outlined,
                    size: 18,
                    color: scheme.primary,
                  ),
                ),
                Expanded(
                  child: Text(
                    _capitalized(text.line(l, languageCode: languageCode)),
                    style: const TextStyle(fontSize: 14.5, height: 1.35),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
