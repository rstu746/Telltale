import 'package:advice_log/theme.dart';
import 'package:flutter/material.dart';

/// The page's main action as a full-width button under the content, in
/// place of a floating button: it never covers a row, at any text size.
class BottomAction extends StatelessWidget {
  const BottomAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.sm,
        ),
        child: FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
          onPressed: onPressed,
          icon: Icon(icon),
          label: Text(label, textAlign: TextAlign.center),
        ),
      ),
    );
  }
}

/// Room under a list for a floating button, which grows with large text.
double floatingButtonClearance(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(56) + 40;
