import 'dart:async';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/pages/symptoms/symptoms_page.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/bottom_action.dart';
import 'package:advice_log/widgets/empty_state.dart';
import 'package:advice_log/widgets/entry_card.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'bloc/journal_bloc.dart';

class JournalPage extends StatefulWidget {
  const JournalPage({super.key});

  @override
  State<JournalPage> createState() => _JournalPageState();
}

class _JournalPageState extends State<JournalPage> {
  final _searchController = TextEditingController();
  Timer? _searchDelay;

  @override
  void dispose() {
    _searchDelay?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// Searches once typing pauses: each search reads every entry.
  void _search(BuildContext context, String query, {bool now = false}) {
    _searchDelay?.cancel();
    final bloc = context.read<JournalBloc>();
    if (now) {
      bloc.add(SearchJournalEvent(query));
      return;
    }
    _searchDelay = Timer(
      const Duration(milliseconds: 300),
      () => bloc.add(SearchJournalEvent(query)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('journal.title'.tr())),
      body: BlocBuilder<JournalBloc, JournalState>(
        builder: (context, state) {
          return switch (state) {
            JournalLoadedState() => _buildContent(context, state),
            _ => const Center(child: CircularProgressIndicator()),
          };
        },
      ),
    );
  }

  Widget _buildContent(BuildContext context, JournalLoadedState state) {
    if (state.totalCount == 0) {
      return EmptyState(
        icon: Icons.menu_book_outlined,
        title: 'journal.empty_title'.tr(),
        subtitle: 'journal.empty_body'.tr(),
        action: FilledButton.icon(
          onPressed: () => openLog(context),
          icon: const Icon(Icons.edit_note),
          label: Text('home.new_log'.tr()),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            AppSpacing.sm,
          ),
          child: TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onChanged: (q) => _search(context, q),
            onSubmitted: (q) => _search(context, q, now: true),
            decoration: InputDecoration(
              hintText: 'journal.search'.tr(),
              prefixIcon: const Icon(Icons.search),
              suffixIcon: state.query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _searchController.clear();
                        _search(context, '', now: true);
                      },
                    ),
            ),
          ),
        ),
        // The two ways to look across entries, with words, not icons.
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            AppSpacing.sm,
          ),
          child: SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                FilledButton.tonalIcon(
                  style: _compact,
                  onPressed: () =>
                      Navigator.of(context).pushNamed(Routes.report.path),
                  icon: const Icon(Icons.description_outlined),
                  label: Text('report.title'.tr()),
                ),
                OutlinedButton.icon(
                  style: _compact,
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SymptomsPage(days: 30),
                    ),
                  ),
                  icon: const Icon(Icons.manage_search),
                  label: Text('symptoms.title'.tr()),
                ),
              ],
            ),
          ),
        ),
        if (state.availableDomains.length > 1)
          // Grows with the text size; scrolls sideways.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.sm),
                  child: ChoiceChip(
                    label: Text('journal.all'.tr()),
                    selected: state.domainFilter == null,
                    onSelected: (_) => context.read<JournalBloc>().add(
                      FilterJournalEvent(null),
                    ),
                  ),
                ),
                for (final domain in state.availableDomains)
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.sm),
                    child: ChoiceChip(
                      avatar: Icon(domain.icon, size: 16, color: domain.color),
                      label: Text(domain.labelKey.tr()),
                      selected: state.domainFilter == domain,
                      onSelected: (selected) => context.read<JournalBloc>().add(
                        FilterJournalEvent(selected ? domain : null),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: state.chats.isEmpty
              ? EmptyState(
                  icon: Icons.search_off,
                  title: 'journal.no_results'.tr(),
                )
              : _buildList(context, state.chats),
        ),
      ],
    );
  }

  Widget _buildList(BuildContext context, List<Chat> chats) {
    final groups = <String, List<Chat>>{};
    for (final chat in chats) {
      final key = DateFormat(
        'MMMM yyyy',
        context.locale.toString(),
      ).format(chat.createdAt);
      (groups[key] ??= []).add(chat);
    }

    // Month headers and entries as one flat list, built as it scrolls.
    final rows = <Object>[
      for (final group in groups.entries) ...[group.key, ...group.value],
    ];
    return ListView.builder(
      // Room under the last entry for the "New log" button.
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        floatingButtonClearance(context),
      ),
      itemCount: rows.length,
      itemBuilder: (context, i) => switch (rows[i]) {
        final String month => Padding(
          padding: const EdgeInsets.only(
            top: AppSpacing.sm,
            bottom: AppSpacing.sm,
          ),
          child: Text(
            month,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        final Chat chat => Padding(
          key: ValueKey(chat.id),
          padding: const EdgeInsets.only(bottom: AppSpacing.sm + 2),
          child: Dismissible(
            key: ValueKey('dismiss-${chat.id}'),
            direction: DismissDirection.endToStart,
            confirmDismiss: (_) => _confirmDelete(context),
            onDismissed: (_) => context.read<JournalBloc>().add(
              DeleteEntryEvent(
                chat.id,
                // Today, Insights and Exercise count it too. The page's
                // context: this row is gone by then.
                onDeleted: () {
                  if (mounted) refreshAll(this.context);
                },
              ),
            ),
            background: Container(
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: AppSpacing.lg),
              decoration: BoxDecoration(
                color: MainColors.errorRed,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: const Icon(Icons.delete_outline, color: white),
            ),
            child: EntryCard(
              chat: chat,
              onTap: () => openLog(context, chatId: chat.id),
            ),
          ),
        ),
        _ => const SizedBox.shrink(),
      },
    );
  }

  Future<bool?> _confirmDelete(BuildContext context) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('chat.delete_title'.tr()),
        content: Text('chat.delete_body'.tr()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('common.cancel'.tr()),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: MainColors.errorRed),
            child: Text('common.delete'.tr()),
          ),
        ],
      ),
    );
  }
}

/// Two buttons side by side: less padding, so the labels fit one line.
final ButtonStyle _compact = ButtonStyle(
  padding: WidgetStateProperty.all(
    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  ),
);
