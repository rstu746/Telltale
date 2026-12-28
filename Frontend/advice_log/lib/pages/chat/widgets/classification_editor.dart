import 'package:advice_log/models/topic.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

class ClassificationResult {
  final HealthDomain domain;
  final String tag;
  final List<Topic> others;

  const ClassificationResult(this.domain, this.tag, [this.others = const []]);
}

/// Bottom sheet to correct an entry's main topic and add or remove others.
Future<ClassificationResult?> showClassificationEditor(
  BuildContext context, {
  required HealthDomain domain,
  String? tag,
  List<Topic> others = const [],
}) {
  return showModalBottomSheet<ClassificationResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) =>
        _ClassificationEditor(domain: domain, tag: tag, others: others),
  );
}

class _ClassificationEditor extends StatefulWidget {
  const _ClassificationEditor({
    required this.domain,
    this.tag,
    this.others = const [],
  });

  final HealthDomain domain;
  final String? tag;
  final List<Topic> others;

  @override
  State<_ClassificationEditor> createState() => _ClassificationEditorState();
}

class _ClassificationEditorState extends State<_ClassificationEditor> {
  late HealthDomain _domain = widget.domain;

  /// Other topics by category; their labels are kept when still chosen.
  late final Map<HealthDomain, Topic> _others = {
    for (final t in widget.others) t.domain: t,
  };
  late final TextEditingController _tagController = TextEditingController(
    text: widget.tag ?? '',
  );

  @override
  void dispose() {
    _tagController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        MediaQuery.viewInsetsOf(context).bottom + AppSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'chat.edit_classification'.tr(),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'chat.domain'.tr(),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final domain in HealthDomain.values)
                  ChoiceChip(
                    avatar: Icon(domain.icon, size: 18, color: domain.color),
                    label: Text(domain.labelKey.tr()),
                    selected: _domain == domain,
                    onSelected: (_) => setState(() => _domain = domain),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _tagController,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'chat.tag'.tr(),
                hintText: 'chat.tag_hint'.tr(),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'chat.other_topics'.tr(),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Text(
              'chat.other_topics_hint'.tr(),
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final domain in HealthDomain.values)
                  if (domain != _domain && domain != HealthDomain.general)
                    FilterChip(
                      avatar: Icon(domain.icon, size: 18, color: domain.color),
                      label: Text(
                        _others[domain]?.label((k) => k.tr()) ??
                            domain.labelKey.tr(),
                      ),
                      selected: _others.containsKey(domain),
                      onSelected: (on) => setState(() {
                        if (on) {
                          _others[domain] = Topic(domain, '');
                        } else {
                          _others.remove(domain);
                        }
                      }),
                    ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(
                  ClassificationResult(_domain, _tagController.text.trim(), [
                    for (final t in _others.values)
                      if (t.domain != _domain) t,
                  ]),
                ),
                child: Text('common.save'.tr()),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
