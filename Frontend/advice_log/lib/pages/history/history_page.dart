import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/pages/home/bloc/home_bloc.dart';
import 'package:advice_log/pages/home/home_page.dart';
import 'package:advice_log/pages/chat/widgets/entry_pieces_view.dart';
import 'package:advice_log/pages/journal/bloc/journal_bloc.dart';
import 'package:advice_log/pages/journal/journal_page.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/pages/symptoms/symptoms_page.dart';
import 'package:advice_log/pages/write/write_sheet.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/noticed_feed.dart';
import 'package:advice_log/services/patterns/quick_things.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/entry_card.dart';
import 'package:advice_log/widgets/soft_card.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// History: a month calendar with each day in the colour of what it was
/// mostly about. Tap a day for its entries; search and filters are a tap
/// away. No endless list of every day.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, this.chats});

  /// Entries to show instead of reading them (tests).
  final List<Chat>? chats;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  List<Chat> _chats = const [];
  bool _loaded = false;
  late DateTime _month;
  DateTime? _selected;
  HealthDomain? _filter;

  @override
  void initState() {
    super.initState();
    final now = clock.now();
    _month = DateTime(now.year, now.month);
    _load();
  }

  Future<void> _load() async {
    final chats =
        widget.chats ??
        (getIt.isRegistered<ChatRepository>()
            ? await getIt<ChatRepository>().getAllChats()
            : const <Chat>[]);
    if (!mounted) return;
    // An entry that was given another date: its new day opens.
    final days = {for (final c in _chats) c.id: Days.start(c.createdAt)};
    final moved = [
      for (final c in chats)
        if (days[c.id] case final was? when was != Days.start(c.createdAt))
          Days.start(c.createdAt),
    ].firstOrNull;
    setState(() {
      _chats = chats;
      _loaded = true;
      if (moved != null) {
        _selected = moved;
        _month = DateTime(moved.year, moved.month);
      }
      // Start on the newest entry's day.
      if (_selected == null && chats.isNotEmpty) {
        final newest = chats
            .map((c) => c.createdAt)
            .reduce((a, b) => a.isAfter(b) ? a : b);
        _selected = Days.start(newest);
        _month = DateTime(newest.year, newest.month);
      }
    });
  }

  List<Chat> get _shown => _filter == null
      ? _chats
      : [
          for (final c in _chats)
            if (c.domains.contains(_filter)) c,
        ];

  Map<DateTime, List<Chat>> get _byDay {
    final out = <DateTime, List<Chat>>{};
    for (final c in _shown) {
      (out[Days.start(c.createdAt)] ??= []).add(c);
    }
    return out;
  }

  /// Everything noticed, with the trends and charts.
  void _openNoticed() {
    final state = context.read<HomeBloc>().state;
    final home = state is HomeInitializedState ? state : null;
    openNoticed(
      context,
      home?.noticed ??
          NoticedSnapshot(items: const [], entries: home?.totalEntries ?? 0),
    );
  }

  Future<void> _search() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const JournalPage()));
    if (!mounted) return;
    // Leave the search behind: the next visit starts clean.
    context.read<JournalBloc>().add(SearchJournalEvent(''));
  }

  Future<void> _pickFilter() async {
    final domains = {for (final c in _chats) ...c.domains}.toList()
      ..sort((a, b) => a.index.compareTo(b.index));
    final picked = await showModalBottomSheet<_FilterChoice>(
      context: context,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            AppSpacing.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'history.filter_title'.tr(),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  ChoiceChip(
                    label: Text('journal.all'.tr()),
                    selected: _filter == null,
                    onSelected: (_) =>
                        Navigator.of(context).pop(const _FilterChoice(null)),
                  ),
                  for (final d in domains)
                    ChoiceChip(
                      avatar: Icon(d.icon, size: 16),
                      label: Text(d.labelKey.tr()),
                      selected: _filter == d,
                      onSelected: (_) =>
                          Navigator.of(context).pop(_FilterChoice(d)),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) setState(() => _filter = picked.domain);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return BlocListener<JournalBloc, JournalState>(
      // Every refresh of the journal (a new entry, a delete, a restore)
      // reads the entries again.
      listener: (_, _) => _load(),
      child: Scaffold(
        appBar: AppBar(
          title: Text('history.title'.tr()),
          actions: [
            IconButton(
              tooltip: 'history.filter'.tr(),
              onPressed: _chats.isEmpty ? null : _pickFilter,
              icon: Badge(
                isLabelVisible: _filter != null,
                smallSize: 8,
                child: const Icon(Icons.tune),
              ),
            ),
            IconButton(
              tooltip: 'history.search'.tr(),
              onPressed: _search,
              icon: const Icon(Icons.search),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  0,
                  AppSpacing.md,
                  120,
                ),
                children: [
                  if (_filter case final f?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: InputChip(
                          avatar: Icon(f.icon, size: 16),
                          label: Text(f.labelKey.tr()),
                          onDeleted: () => setState(() => _filter = null),
                          deleteButtonTooltipMessage: 'history.clear_filter'
                              .tr(),
                        ),
                      ),
                    ),
                  SoftCard(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.sm,
                      AppSpacing.sm,
                      AppSpacing.sm,
                      AppSpacing.md,
                    ),
                    child: MonthCalendar(
                      month: _month,
                      byDay: _byDay,
                      selected: _selected,
                      onMonth: (m) => setState(() => _month = m),
                      onDay: (d) => setState(() => _selected = d),
                    ),
                  ),
                  _Legend(byDay: _byDay, month: _month),
                  _DayEntries(day: _selected, chats: _byDay[_selected] ?? []),
                  const SizedBox(height: AppSpacing.md),
                  SoftCard(
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      key: const Key('history_noticed'),
                      minTileHeight: 56,
                      leading: Icon(
                        Icons.insights_outlined,
                        color: scheme.primary,
                      ),
                      title: Text(
                        'noticed.title'.tr(),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text('history.noticed_body'.tr()),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _openNoticed(),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),
                  SoftCard(
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      minTileHeight: 56,
                      leading: Icon(Icons.manage_search, color: scheme.primary),
                      title: Text(
                        'symptoms.title'.tr(),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const SymptomsPage(days: 30),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _FilterChoice {
  const _FilterChoice(this.domain);

  final HealthDomain? domain;
}

/// The colour of a day: the topic most of its entries were about.
TopicColor? dayTopic(List<Chat> chats) {
  if (chats.isEmpty) return null;
  final counts = <TopicColor, int>{};
  for (final c in chats) {
    final t = topicOfDomain(c.domain);
    counts[t] = (counts[t] ?? 0) + 1;
  }
  return counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
}

/// A month grid, Monday first. Days with entries are filled in the colour
/// of their main topic and read out with what they were about.
class MonthCalendar extends StatelessWidget {
  const MonthCalendar({
    super.key,
    required this.month,
    required this.byDay,
    required this.selected,
    required this.onMonth,
    required this.onDay,
  });

  final DateTime month;
  final Map<DateTime, List<Chat>> byDay;
  final DateTime? selected;
  final ValueChanged<DateTime> onMonth;
  final ValueChanged<DateTime> onDay;

  @override
  Widget build(BuildContext context) {
    final locale = context.locale.toString();
    final scheme = Theme.of(context).colorScheme;
    final today = Days.start(clock.now());
    final first = DateTime(month.year, month.month);
    final lead = (first.weekday + 6) % 7;
    final count = DateTime(month.year, month.month + 1, 0).day;
    final cells = <DateTime?>[
      for (var i = 0; i < lead; i++) null,
      for (var d = 1; d <= count; d++) DateTime(month.year, month.month, d),
    ];
    while (cells.length % 7 != 0) {
      cells.add(null);
    }
    final canNext = DateTime(
      month.year,
      month.month + 1,
    ).isBefore(DateTime(today.year, today.month + 1));
    // Monday to Sunday, short names in the app's language.
    final monday = DateTime(2024, 1, 1);
    final weekdays = [
      for (var i = 0; i < 7; i++)
        DateFormat('EEEEE', locale).format(monday.add(Duration(days: i))),
    ];
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'history.prev_month'.tr(),
              onPressed: () => onMonth(DateTime(month.year, month.month - 1)),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                toBeginningOfSentenceCase(
                  DateFormat('MMMM yyyy', locale).format(month),
                ),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            IconButton(
              tooltip: 'history.next_month'.tr(),
              onPressed: canNext
                  ? () => onMonth(DateTime(month.year, month.month + 1))
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ExcludeSemantics(
          child: Row(
            children: [
              for (final w in weekdays)
                Expanded(
                  child: Text(
                    w,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        for (var r = 0; r < cells.length; r += 7)
          Row(
            children: [
              for (final day in cells.sublist(r, r + 7))
                Expanded(
                  child: day == null
                      ? const SizedBox(height: 46)
                      : _DayCell(
                          day: day,
                          chats: byDay[day] ?? const [],
                          today: day == today,
                          future: day.isAfter(today),
                          selected: day == selected,
                          onTap: () => onDay(day),
                        ),
                ),
            ],
          ),
      ],
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.chats,
    required this.today,
    required this.future,
    required this.selected,
    required this.onTap,
  });

  final DateTime day;
  final List<Chat> chats;
  final bool today;
  final bool future;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final topic = dayTopic(chats);
    final names = {
      for (final c in chats)
        ComplaintNames.ofTag(c.domain, c.tag, (k) => k.tr()),
    }.join(', ');
    final date = DateFormat(
      'EEEE d MMMM',
      context.locale.toString(),
    ).format(day);
    final label = chats.isEmpty
        ? 'history.day_none'.tr(namedArgs: {'date': date})
        : 'history.day_label'.tr(namedArgs: {'date': date, 'what': names});
    final fill = topic?.of(context);
    return Semantics(
      label: label,
      button: !future,
      selected: selected,
      excludeSemantics: true,
      child: InkWell(
        onTap: future ? null : onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          height: 46,
          child: Center(
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: fill,
                border: selected
                    ? Border.all(color: scheme.onSurface, width: 2.5)
                    : today && fill == null
                    ? Border.all(color: scheme.primary, width: 1.5)
                    : null,
              ),
              child: Text(
                '${day.day}',
                style: TextStyle(
                  fontWeight: today || fill != null
                      ? FontWeight.w800
                      : FontWeight.w500,
                  color: fill != null
                      ? Colors.white
                      : future
                      ? scheme.onSurfaceVariant.withValues(alpha: 0.5)
                      : scheme.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The colours used this month, each with its word.
class _Legend extends StatelessWidget {
  const _Legend({required this.byDay, required this.month});

  final Map<DateTime, List<Chat>> byDay;
  final DateTime month;

  @override
  Widget build(BuildContext context) {
    final topics = <TopicColor>{
      for (final e in byDay.entries)
        if (e.key.year == month.year && e.key.month == month.month)
          if (dayTopic(e.value) case final t?) t,
    }.toList()..sort((a, b) => a.index.compareTo(b.index));
    if (topics.isEmpty) return const SizedBox(height: AppSpacing.sm);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, AppSpacing.sm + 4, 4, 0),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final t in topics) TopicPill(topic: t, label: t.labelKey.tr()),
        ],
      ),
    );
  }
}

/// The entries of the day tapped.
class _DayEntries extends StatelessWidget {
  const _DayEntries({required this.day, required this.chats});

  final DateTime? day;
  final List<Chat> chats;

  @override
  Widget build(BuildContext context) {
    final d = day;
    if (d == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final title = DateFormat(
      'EEEE d MMMM',
      context.locale.toString(),
    ).format(d);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(title: toBeginningOfSentenceCase(title)),
        if (chats.isEmpty)
          SoftCard(
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'history.nothing_that_day'.tr(),
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => showWriteSheet(context, day: d),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text('history.write_day'.tr()),
                ),
              ],
            ),
          )
        else
          for (final chat in chats)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm + 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  EntryCard(
                    chat: chat,
                    onTap: () => openLog(context, chatId: chat.id),
                    below: _pieces(context, chat),
                  ),
                  _TappedThings(key: ValueKey(chat.id), chatId: chat.id),
                ],
              ),
            ),
      ],
    );
  }
}

/// The entry's pieces, read-only: where, what it was like, medicine,
/// exercise, readings. Tapping the card opens the entry to change them.
Widget? _pieces(BuildContext context, Chat chat) {
  try {
    final pieces = getIt<ChatRepository>().piecesFor(chat);
    return EntryPiecesSummary(
      pieces: pieces,
      languageCode: context.locale.languageCode,
      // What was tapped shows under the card, with a way to take it off.
      shownElsewhere: EntryThings.tapped(chat.id).toSet(),
    );
  } on Object {
    return null;
  }
}

/// What was tapped for an entry's day ("Little water", "Short night"), as
/// small chips under it, each with a way to take it off.
class _TappedThings extends StatefulWidget {
  const _TappedThings({super.key, required this.chatId});

  final String chatId;

  @override
  State<_TappedThings> createState() => _TappedThingsState();
}

class _TappedThingsState extends State<_TappedThings> {
  late List<String> _choices = EntryThings.tapped(widget.chatId);

  Future<void> _remove(String choice) async {
    await EntryThings.untap(widget.chatId, choice);
    if (!mounted) return;
    setState(() => _choices = EntryThings.tapped(widget.chatId));
    // The patterns count without it now.
    SpottedPatterns.invalidate();
    SpottedLinks.changed.value++;
  }

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final c in _choices)
        if (QuickThings.choice(c) case final choice?) choice,
    ];
    if (shown.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs + 2, left: 4),
      child: Wrap(
        spacing: AppSpacing.xs + 2,
        runSpacing: AppSpacing.xs,
        children: [
          for (final c in shown)
            InputChip(
              key: Key('tapped_${c.id}'),
              label: Text(c.labelKey.tr()),
              labelStyle: const TextStyle(fontSize: 13),
              visualDensity: VisualDensity.compact,
              deleteButtonTooltipMessage: 'history.remove_thing'.tr(
                namedArgs: {'what': c.labelKey.tr()},
              ),
              onDeleted: () => _remove(c.id),
            ),
        ],
      ),
    );
  }
}
