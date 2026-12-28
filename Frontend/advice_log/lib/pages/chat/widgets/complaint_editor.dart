import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/pages/settings/conditions_page.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// The entry's complaints as the user corrected them.
class ComplaintEdit {
  const ComplaintEdit(this.topics, this.links);

  /// The main complaint first.
  final List<Topic> topics;

  /// Complaint key to long-term condition.
  final Map<String, String> links;
}

/// Lets the user correct each complaint on its own: pain rather than an
/// injury, part of their long-term condition, another name, removed, or
/// one the app missed.
Future<ComplaintEdit?> showComplaintEditor(
  BuildContext context, {
  required List<Topic> topics,
  Map<String, String> links = const {},
}) => showModalBottomSheet<ComplaintEdit>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  builder: (_) => _ComplaintEditor(topics: topics, links: links),
);

class _ComplaintEditor extends StatefulWidget {
  const _ComplaintEditor({required this.topics, required this.links});

  final List<Topic> topics;
  final Map<String, String> links;

  @override
  State<_ComplaintEditor> createState() => _ComplaintEditorState();
}

class _ComplaintEditorState extends State<_ComplaintEditor> {
  late final List<Topic> _topics = [...widget.topics];
  late final Map<String, String> _links = {...widget.links};
  List<String> _conditions = Conditions.all;

  String get _lang => context.locale.languageCode;

  bool _isBody(Topic t) =>
      t.domain == HealthDomain.pain || t.domain == HealthDomain.injury;

  void _replace(int i, Topic t) {
    final oldKey = ComplaintCounts.keyOf(_topics[i]);
    final link = _links.remove(oldKey);
    _topics[i] = t;
    if (link != null) _links[ComplaintCounts.keyOf(t)] = link;
  }

  Future<void> _rename(int i) async {
    final controller = TextEditingController(text: _topics[i].tag);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('complaints.rename'.tr()),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text('common.save'.tr()),
          ),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) {
      setState(() => _replace(i, Topic(_topics[i].domain, name)));
    }
  }

  Future<void> _addCondition(int i) async {
    final added = await showAddCondition(context);
    if (added == null) return;
    setState(() {
      _conditions = Conditions.all;
      _links[ComplaintCounts.keyOf(_topics[i])] = added;
    });
  }

  Future<void> _addComplaint() async {
    final domain = await showModalBottomSheet<HealthDomain>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final d in HealthDomain.values)
                if (d != HealthDomain.general)
                  ActionChip(
                    avatar: Icon(d.icon, size: 18, color: d.color),
                    label: Text(d.labelKey.tr()),
                    onPressed: () => Navigator.pop(context, d),
                  ),
            ],
          ),
        ),
      ),
    );
    if (domain == null) return;
    setState(() => _topics.add(Topic(domain, '')));
    await _rename(_topics.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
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
              'complaints.title'.tr(),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              'complaints.hint'.tr(),
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final (i, t) in _topics.indexed)
              Card(
                child: ListTile(
                  leading: Icon(t.domain.icon, color: t.domain.color),
                  title: Text(t.label((k) => k.tr())),
                  subtitle: Text(
                    _links[ComplaintCounts.keyOf(t)] == null
                        ? t.domain.labelKey.tr()
                        : 'complaints.part_of'.tr(
                            namedArgs: {
                              'name': _links[ComplaintCounts.keyOf(t)]!,
                            },
                          ),
                  ),
                  trailing: PopupMenuButton<String>(
                    tooltip: 'complaints.change'.tr(),
                    icon: const Icon(Icons.edit_outlined),
                    onSelected: (v) async {
                      final key = ComplaintCounts.keyOf(t);
                      if (v == 'pain' || v == 'injury') {
                        setState(
                          () => _replace(
                            i,
                            Conditions.switchKind(
                              t,
                              v == 'pain'
                                  ? HealthDomain.pain
                                  : HealthDomain.injury,
                              _lang,
                            ),
                          ),
                        );
                      } else if (v == 'rename') {
                        await _rename(i);
                      } else if (v == 'remove') {
                        setState(() {
                          _links.remove(key);
                          _topics.removeAt(i);
                        });
                      } else if (v == 'unlink') {
                        setState(() => _links.remove(key));
                      } else if (v == 'new-condition') {
                        await _addCondition(i);
                      } else if (v.startsWith('link:')) {
                        setState(() => _links[key] = v.substring(5));
                      }
                    },
                    itemBuilder: (_) => [
                      if (_isBody(t) && t.domain == HealthDomain.injury)
                        PopupMenuItem(
                          value: 'pain',
                          child: Text('complaints.to_pain'.tr()),
                        ),
                      if (_isBody(t) && t.domain == HealthDomain.pain)
                        PopupMenuItem(
                          value: 'injury',
                          child: Text('complaints.to_injury'.tr()),
                        ),
                      for (final c in _conditions)
                        if (_links[ComplaintCounts.keyOf(t)] != c)
                          PopupMenuItem(
                            value: 'link:$c',
                            child: Text(
                              'complaints.link'.tr(namedArgs: {'name': c}),
                            ),
                          ),
                      if (_links.containsKey(ComplaintCounts.keyOf(t)))
                        PopupMenuItem(
                          value: 'unlink',
                          child: Text('complaints.unlink'.tr()),
                        ),
                      PopupMenuItem(
                        value: 'new-condition',
                        child: Text('complaints.link_new'.tr()),
                      ),
                      PopupMenuItem(
                        value: 'rename',
                        child: Text('complaints.rename'.tr()),
                      ),
                      if (_topics.length > 1)
                        PopupMenuItem(
                          value: 'remove',
                          child: Text('complaints.remove'.tr()),
                        ),
                    ],
                  ),
                ),
              ),
            TextButton.icon(
              onPressed: _addComplaint,
              icon: const Icon(Icons.add),
              label: Text('complaints.add'.tr()),
            ),
            const SizedBox(height: AppSpacing.sm),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _topics.isEmpty
                    ? null
                    : () => Navigator.pop(
                        context,
                        ComplaintEdit(_topics, {
                          for (final e in _links.entries)
                            if (_topics.any(
                              (t) => ComplaintCounts.keyOf(t) == e.key,
                            ))
                              e.key: e.value,
                        }),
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
