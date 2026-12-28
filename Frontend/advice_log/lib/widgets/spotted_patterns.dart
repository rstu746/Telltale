import 'dart:async';

import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

String _tr(String key, {Map<String, String>? args}) => key.tr(namedArgs: args);

/// On a receipt: the noticed link this entry fits, and that it is in the
/// doctor report. Nothing when it fits none. No counts.
class PatternReceiptNote extends StatefulWidget {
  const PatternReceiptNote({
    super.key,
    required this.day,
    required this.complaints,
  });

  final DateTime day;

  /// The complaint keys of the entry: a link about another complaint on
  /// the same day is not what this entry fits.
  final Set<String> complaints;

  @override
  State<PatternReceiptNote> createState() => _PatternReceiptNoteState();
}

class _PatternReceiptNoteState extends State<PatternReceiptNote> {
  String? _text;

  @override
  void initState() {
    super.initState();
    SpottedLinks.changed.addListener(_reload);
    unawaited(_load());
  }

  @override
  void dispose() {
    SpottedLinks.changed.removeListener(_reload);
    super.dispose();
  }

  void _reload() => unawaited(_load());

  Future<void> _load() async {
    try {
      final s = await SpottedLinks.current(translate: _tr);
      final l = SpottedLinks.fits(s, widget.day, complaints: widget.complaints);
      if (l == null || !mounted) return;
      setState(
        () => _text = receiptNote(
          SpottedLinks.about(s, l, _tr),
          inReport: ReportPatterns.inReport(l),
          translate: _tr,
        ),
      );
    } catch (e) {
      debugPrint('No pattern note: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = _text;
    if (text == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.insights_outlined, size: 18, color: scheme.primary),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              text,
              key: const Key('receipt_pattern_note'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// "This fits something I've noticed: headaches on days you mentioned
/// drinking little water. It's in your report to discuss."
String receiptNote(
  String what, {
  required bool inReport,
  required String Function(String key, {Map<String, String>? args}) translate,
}) => [
  translate('spotted.receipt_note', args: {'what': what}),
  if (inReport) translate('spotted.receipt_in_report'),
].join(' ');
