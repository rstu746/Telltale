import 'package:advice_log/pages/home/bloc/home_bloc.dart';
import 'package:advice_log/pages/home/home_page.dart';
import 'package:advice_log/pages/insights/insights_page.dart';
import 'package:advice_log/services/noticed_feed.dart';
import 'package:advice_log/services/patterns/link_reactions.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/link_react_row.dart';
import 'package:advice_log/widgets/soft_card.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Everything the app noticed across entries, each in the doctor report
/// unless left out. The days behind each are one tap away, never in the
/// headline.
class NoticedPage extends StatelessWidget {
  const NoticedPage({super.key, required this.snapshot});

  final NoticedSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    // The newest read when Home has one: the AI may finish while this is
    // open.
    return BlocBuilder<HomeBloc, HomeState>(
      builder: (context, state) => ValueListenableBuilder<int>(
        // A reaction shows at once, before the read comes back.
        valueListenable: SpottedLinks.changed,
        builder: (context, _, _) => _page(
          context,
          state is HomeInitializedState ? state.noticed ?? snapshot : snapshot,
        ),
      ),
    );
  }

  Widget _page(BuildContext context, NoticedSnapshot all) {
    final scheme = Theme.of(context).colorScheme;
    final small = TextStyle(color: scheme.onSurfaceVariant, fontSize: 13);
    final hidden = LinkReactions.hidden();
    final hiddenIds = {for (final h in hidden) h.id};
    final s = NoticedSnapshot(
      items: [
        for (final i in all.items)
          if (i.link == null || !hiddenIds.contains(i.link!.id)) i,
      ],
      entries: all.entries,
      byModel: all.byModel,
      modelOn: all.modelOn,
    );
    return Scaffold(
      appBar: AppBar(title: Text('noticed.all_title'.tr())),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.xl,
        ),
        children: [
          if (!s.looking)
            NoticedProgress(entries: s.entries)
          else if (s.items.isEmpty)
            SoftCard(child: Text(noticedNothingKey(s).tr())),
          if (s.items.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            for (final item in s.items)
              _NoticedTile(key: ValueKey(item.link?.id), item: item),
          ],
          if (s.entries > 0) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, AppSpacing.sm, 4, 0),
              child: Text(
                (s.byModel
                        ? 'spotted.by_model'
                        : s.modelOn
                        ? 'noticed.by_words_reading'
                        : 'noticed.by_words')
                    .tr(),
                style: small,
              ),
            ),
            if (!s.modelOn) const TurnOnAiRow(),
          ],
          const SizedBox(height: AppSpacing.md),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text('spotted.note'.tr(), style: small),
          ),
          const SizedBox(height: AppSpacing.md),
          SoftCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              minTileHeight: 56,
              leading: Icon(Icons.insights_outlined, color: scheme.primary),
              title: Text(
                'noticed.trends'.tr(),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text('noticed.trends_body'.tr()),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  // ignore: prefer_const_constructors
                  builder: (_) => InsightsPage(),
                ),
              ),
            ),
          ),
          if (hidden.isNotEmpty) _HiddenLinks(hidden: hidden),
        ],
      ),
    );
  }
}

/// One noticed link: the sentence, whether it is in the doctor report
/// (with a way to leave it out or add it back), and the days behind it on
/// tap. Counts only there, never in the headline.
class _NoticedTile extends StatefulWidget {
  const _NoticedTile({super.key, required this.item});

  final NoticedItem item;

  @override
  State<_NoticedTile> createState() => _NoticedTileState();
}

class _NoticedTileState extends State<_NoticedTile> {
  late bool _inReport = widget.item.inReport;
  bool _open = false;

  Future<void> _toggle() async {
    final link = widget.item.link;
    if (link == null) return;
    final next = !_inReport;
    await ReportPatterns.setInReport(link, next);
    if (!mounted) return;
    setState(() => _inReport = next);
    // Home, the doctor preview and receipts read it again.
    SpottedLinks.changed.value++;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final scheme = Theme.of(context).colorScheme;
    final small = TextStyle(color: scheme.onSurfaceVariant, fontSize: 13);
    final days = [
      for (final d in item.days)
        DateFormat('d MMM', context.locale.toString()).format(d),
    ].join(', ');
    final detail = [
      if (days.isNotEmpty) days,
      if (item.detail.isNotEmpty) item.detail,
    ].join('. ');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm + 4),
      child: SoftCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                TopicPill(topic: item.topic, label: item.topic.labelKey.tr()),
                const Spacer(),
                Icon(
                  _inReport
                      ? Icons.description_outlined
                      : Icons.do_not_disturb_on_outlined,
                  size: 20,
                  color: _inReport ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm + 2),
            Text(
              item.sentence,
              key: const Key('noticed_sentence'),
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                height: 1.3,
              ),
            ),
            if (item.contrast.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                item.contrast,
                key: const Key('noticed_contrast'),
                style: const TextStyle(fontSize: 15, height: 1.3),
              ),
            ],
            const SizedBox(height: AppSpacing.xs + 2),
            Text(
              (_inReport ? 'spotted.in_report' : 'spotted.left_out').tr(),
              style: small,
            ),
            if (_open && detail.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(detail, style: small.copyWith(height: 1.35)),
            ],
            Wrap(
              spacing: AppSpacing.xs,
              children: [
                if (item.link != null)
                  TextButton(
                    onPressed: _toggle,
                    child: Text(
                      (_inReport ? 'spotted.leave_out' : 'spotted.add_back')
                          .tr(),
                    ),
                  ),
                if (detail.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() => _open = !_open),
                    child: Text(
                      (_open ? 'spotted.hide_days' : 'spotted.see_days').tr(),
                    ),
                  ),
              ],
            ),
            if (item.link case final link?) ...[
              const Divider(height: AppSpacing.md),
              LinkReactRow(key: ValueKey('react_${link.id}'), link: link),
            ],
          ],
        ),
      ),
    );
  }
}

/// The links the user said don't fit them, each with "Show again".
class _HiddenLinks extends StatelessWidget {
  const _HiddenLinks({required this.hidden});

  final List<({String id, String observation})> hidden;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, AppSpacing.xs),
            child: Text(
              'react.hidden_title'.tr(),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, AppSpacing.sm),
            child: Text(
              'react.hidden_body'.tr(),
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
          ),
          for (final h in hidden)
            Padding(
              key: ValueKey('hidden_${h.id}'),
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: SoftCard(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.xs,
                  AppSpacing.xs,
                  AppSpacing.xs,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        h.observation,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ),
                    TextButton(
                      key: Key('show_again_${h.id}'),
                      onPressed: () async {
                        await LinkReactions.setById(h.id, null);
                        SpottedLinks.changed.value++;
                      },
                      child: Text('react.show_again'.tr()),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
