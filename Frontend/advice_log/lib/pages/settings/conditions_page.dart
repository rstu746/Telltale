import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/bottom_action.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Asks for a long-term condition to add (a suggestion or typed); returns
/// its name once added.
Future<String?> showAddCondition(BuildContext context) async {
  final controller = TextEditingController();
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('conditions.add'.tr()),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: controller,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(hintText: 'conditions.hint'.tr()),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final s in Conditions.suggestions)
                if (!Conditions.all.contains(s))
                  ActionChip(
                    label: Text(s),
                    onPressed: () => Navigator.pop(context, s),
                  ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('common.cancel'.tr()),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text.trim()),
          child: Text('conditions.add_button'.tr()),
        ),
      ],
    ),
  );
  if (name == null || name.isEmpty) return null;
  await Conditions.add(name);
  return Conditions.all.firstWhere(
    (c) => c.toLowerCase() == name.toLowerCase(),
  );
}

/// Settings > Long-term conditions: what the user lives with, so complaints
/// can be logged as part of it rather than as something new.
class ConditionsPage extends StatefulWidget {
  const ConditionsPage({super.key});

  @override
  State<ConditionsPage> createState() => _ConditionsPageState();
}

class _ConditionsPageState extends State<ConditionsPage> {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final all = Conditions.all;
    return Scaffold(
      appBar: AppBar(title: Text('conditions.title'.tr())),
      bottomNavigationBar: BottomAction(
        icon: Icons.add,
        label: 'conditions.add'.tr(),
        onPressed: () async {
          await showAddCondition(context);
          setState(() {});
        },
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.lg,
        ),
        children: [
          Text(
            'conditions.body'.tr(),
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
          ),
          const SizedBox(height: AppSpacing.md),
          if (all.isEmpty)
            Text(
              'conditions.empty'.tr(),
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          for (final c in all)
            Card(
              child: ListTile(
                leading: Icon(Icons.favorite_outline, color: scheme.primary),
                title: Text(c),
                trailing: IconButton(
                  tooltip: 'conditions.remove'.tr(),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    await Conditions.remove(c);
                    setState(() {});
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}
