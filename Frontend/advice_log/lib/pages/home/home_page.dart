import 'package:advice_log/models/chat.dart';
import 'package:advice_log/pages/challenges/challenge_widgets.dart';
import 'package:advice_log/pages/exercise/bloc/exercise_bloc.dart';
import 'package:advice_log/pages/home/backup_card.dart';
import 'package:advice_log/pages/home/noticed_page.dart';
import 'package:advice_log/pages/medicines/today_medicines_card.dart';
import 'package:advice_log/pages/move/move_week.dart';
import 'package:advice_log/pages/packs/pack_today_card.dart';
import 'package:advice_log/pages/plus/plan_notice.dart';
import 'package:advice_log/pages/settings/ai_page.dart';
import 'package:advice_log/pages/settings/settings_page.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/pages/write/write_sheet.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/noticed_feed.dart';
import 'package:advice_log/services/patterns/link_reactions.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:advice_log/services/translator.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/link_react_row.dart';
import 'package:advice_log/widgets/soft_card.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'bloc/home_bloc.dart';

/// Home: yesterday's entry with one follow-up question, today's medicines,
/// what the app noticed (when there is something) and this week's movement.
/// Little to scroll.
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<HomeBloc, HomeState>(
      builder: (context, state) => switch (state) {
        HomeInitializedState() => _content(context, state),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }

  Widget _content(BuildContext context, HomeInitializedState state) {
    return RefreshIndicator(
      onRefresh: () async =>
          context.read<HomeBloc>().add(InitializeHomeEvent()),
      child: ListView(
        // Room for the floating tab bar.
        padding: const EdgeInsets.only(bottom: 120),
        children: [
          HomeHeader(name: state.profile.name),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const PlanNotice(),
                if (state.crisisCheck case final chat?)
                  _CrisisCheckCard(chat: chat),
                _LastEntryCard(state: state),
                const SizedBox(height: AppSpacing.md),
                // Today's doses first: something to do now.
                const TodayMedicinesCard(),
                BackupCard(
                  entries: state.totalEntries,
                  busy: state.crisisCheck != null,
                ),
                _NoticedSection(snapshot: state.noticed),
                const _MoveCard(),
                const SizedBox(height: AppSpacing.md),
                const ChallengesCard(),
                const PackTodayCard(),
                // The trial offer and other quiet plan lines: under the
                // cards, never before the user's own entry.
                const PlanNotice(lines: true),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The colours of the sky at this time of day.
({List<Color> colors, bool lightText}) skyAt(DateTime now, bool dark) {
  final h = now.hour;
  final part = h >= 5 && h < 12
      ? 0
      : h >= 12 && h < 18
      ? 1
      : 2;
  if (dark) {
    return (
      colors: const [
        [Color(0xFF5B3A2E), Color(0xFF2B2522)],
        [Color(0xFF1E4A5A), Color(0xFF1A3330)],
        [Color(0xFF2C2D6B), Color(0xFF34264F)],
      ][part],
      lightText: true,
    );
  }
  return (
    colors: const [
      [Color(0xFFFFC7A1), Color(0xFFFFEAD2)],
      [Color(0xFF9ED6F2), Color(0xFFD3F1E8)],
      [Color(0xFF5F63D1), Color(0xFFB596E0)],
    ][part],
    lightText: part == 2,
  );
}

/// Date, greeting and the profile button over a time-of-day gradient.
class HomeHeader extends StatelessWidget {
  const HomeHeader({super.key, required this.name});

  final String name;

  String _greetingKey(DateTime now) {
    final hour = now.hour;
    if (hour < 12) return 'home.greeting_morning';
    if (hour < 18) return 'home.greeting_afternoon';
    return 'home.greeting_evening';
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final dark = Theme.of(context).brightness == Brightness.dark;
    final sky = skyAt(now, dark);
    final fg = sky.lightText ? Colors.white : const Color(0xFF1E2A27);
    final greeting = _greetingKey(now).tr();
    final top = MediaQuery.paddingOf(context).top;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg - 4,
        top + AppSpacing.md,
        AppSpacing.md,
        AppSpacing.lg + 4,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: sky.colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  DateFormat(
                    'EEEE d MMMM',
                    context.locale.toString(),
                  ).format(now),
                  style: TextStyle(
                    color: fg.withValues(alpha: 0.8),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                // Already large: it grows less than body text, so that
                // "Goedemiddag" stays on one line on a small phone.
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.3,
                  child: Text(
                    name.isEmpty ? greeting : '$greeting, $name',
                    style: TextStyle(
                      color: fg,
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      height: 1.15,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          _ProfileButton(name: name, color: fg),
        ],
      ),
    );
  }
}

class _ProfileButton extends StatelessWidget {
  const _ProfileButton({required this.name, required this.color});

  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty
        ? null
        : name.trim().characters.first.toUpperCase();
    return Tooltip(
      message: 'shell.me'.tr(),
      child: Material(
        color: Colors.white.withValues(alpha: 0.35),
        shape: CircleBorder(
          side: BorderSide(color: color.withValues(alpha: 0.25)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => const SettingsPage())),
          child: SizedBox.square(
            dimension: 48,
            child: Center(
              child: initial == null
                  ? Icon(Icons.person_outline, color: color)
                  : ExcludeSemantics(
                      child: Text(
                        initial,
                        style: TextStyle(
                          color: color,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Yesterday" (or "Last entry, Friday"): a short quote, up to three
/// topics, and one question about an ongoing complaint.
class _LastEntryCard extends StatelessWidget {
  const _LastEntryCard({required this.state});

  final HomeInitializedState state;

  String _when(BuildContext context, DateTime at) {
    final days = Days.between(at, DateTime.now());
    if (days <= 0) return 'home.entry_today'.tr();
    if (days == 1) return 'home.entry_yesterday'.tr();
    final day = days < 7
        ? DateFormat('EEEE', context.locale.toString()).format(at)
        : DateFormat('d MMMM', context.locale.toString()).format(at);
    return 'home.entry_last'.tr(namedArgs: {'day': day});
  }

  static String quote(String words) {
    final flat = words
        .replaceAll(ComplaintTimeline.messageBreak, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (flat.length <= 140) return flat;
    final cut = flat.substring(0, 140);
    final space = cut.lastIndexOf(' ');
    return '${space > 80 ? cut.substring(0, space) : cut}…';
  }

  @override
  Widget build(BuildContext context) {
    final latest = state.latest;
    final scheme = Theme.of(context).colorScheme;
    final followUp = state.followUps.firstOrNull;
    if (latest == null) return const _FirstEntryCard();
    final topics = latest.topics.take(3).toList();
    final words = quote(state.latestWords);
    return SoftCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => openLog(context, chatId: latest.id),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md + 2,
                AppSpacing.md + 2,
                AppSpacing.md,
                AppSpacing.md,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _when(context, latest.createdAt),
                          style: TextStyle(
                            color: scheme.primary,
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right,
                        color: scheme.onSurfaceVariant,
                        semanticLabel: 'home.open_entry'.tr(),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    words.isEmpty ? latest.title : '“$words”',
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                  if (topics.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.sm + 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final t in topics)
                          TopicPill(
                            topic: topicOfDomain(t.domain),
                            icon: t.domain.icon,
                            label: ComplaintNames.ofTag(
                              t.domain,
                              t.tag,
                              (k) => k.tr(),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (followUp != null) _FollowUpQuestion(chat: followUp),
        ],
      ),
    );
  }
}

/// Before the first entry: where to start.
class _FirstEntryCard extends StatelessWidget {
  const _FirstEntryCard();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'home.first_title'.tr(),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            'home.first_body'.tr(),
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.35),
          ),
          const SizedBox(height: AppSpacing.md),
          FilledButton.icon(
            onPressed: () => showWriteSheet(context),
            icon: const Icon(Icons.edit_outlined),
            label: Text('nav.write'.tr()),
          ),
        ],
      ),
    );
  }
}

/// "Headache: how is it today?" with Gone / Better / Same / Worse.
class _FollowUpQuestion extends StatelessWidget {
  const _FollowUpQuestion({required this.chat});

  final Chat chat;

  void _answer(BuildContext context, String outcome) {
    context.read<HomeBloc>().add(
      FollowUpEvent(chat.id, 'reminders.update_$outcome'.tr()),
    );
    if (outcome == 'worse') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('reminders.worse_hint'.tr()),
          action: SnackBarAction(
            label: 'reminders.add_details'.tr(),
            onPressed: () => openLog(context, chatId: chat.id),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = ComplaintNames.ofTag(chat.domain, chat.tag, (k) => k.tr());
    final topic = topicOfDomain(chat.domain);
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md + 2,
        AppSpacing.md,
        AppSpacing.md + 2,
        AppSpacing.md + 2,
      ),
      decoration: BoxDecoration(color: topic.wash(context)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(chat.domain.icon, size: 18, color: topic.of(context)),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'home.follow_question'.tr(namedArgs: {'name': name}),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 4),
          Row(
            children: [
              for (final (i, outcome) in const [
                'gone',
                'better',
                'same',
                'worse',
              ].indexed) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      minimumSize: const Size(44, 48),
                      backgroundColor:
                          Theme.of(context).brightness == Brightness.dark
                          ? scheme.surfaceContainerHigh
                          : Colors.white,
                      side: BorderSide(color: scheme.outlineVariant),
                    ),
                    onPressed: () => _answer(context, outcome),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'reminders.$outcome'.tr(),
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Opens "Everything noticed".
void openNoticed(BuildContext context, NoticedSnapshot snapshot) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => NoticedPage(snapshot: snapshot)),
    );

/// The top finding, only when there is one. Everything noticed, the trends
/// and the charts are also reached from History.
class _NoticedSection extends StatelessWidget {
  const _NoticedSection({required this.snapshot});

  final NoticedSnapshot? snapshot;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    // A reaction shows at once, before the read comes back.
    valueListenable: SpottedLinks.changed,
    builder: (context, _, _) => _card(context),
  );

  Widget _card(BuildContext context) {
    final s = snapshot;
    if (s == null || !s.looking) return const SizedBox.shrink();
    // A pair just said not to fit goes at once, before the read comes back.
    final top = s.items
        .where((i) => i.link == null || !LinkReactions.isHidden(i.link!.id))
        .firstOrNull;
    if (top == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          title: 'noticed.title'.tr(),
          action: TextButton(
            onPressed: () => openNoticed(context, s),
            child: Text('noticed.see_all'.tr()),
          ),
        ),
        InsightCard(
          topic: top.topic,
          text: top.sentence,
          // On the card only when it fits one line; always in Everything
          // noticed.
          secondLine: top.contrast,
          badge: top.inReport
              ? 'noticed.in_report'.tr()
              : 'noticed.left_out'.tr(),
          onTap: () => openNoticed(context, s),
          footer: top.link == null
              ? null
              : LinkReactRow(
                  key: ValueKey('react_${top.link!.id}'),
                  link: top.link!,
                ),
        ),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }
}

/// What to say when nothing was noticed: that the AI read the entries
/// only when a read actually got through.
String noticedNothingKey(NoticedSnapshot s) => s.byModel
    ? 'noticed.nothing_read'
    : s.modelOn
    ? 'noticed.nothing_reading'
    : 'noticed.nothing_yet';

/// "Turn on the AI": the AI on this phone reads between the lines much
/// better than the app's own word list. Opens the page where it is added.
class TurnOnAiRow extends StatelessWidget {
  const TurnOnAiRow({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Material(
        color: Colors.transparent,
        child: ListTile(
          key: const Key('turn_on_ai'),
          minTileHeight: 48,
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: Icon(Icons.auto_awesome_outlined, color: scheme.primary),
          title: Text(
            'spotted.get_model'.tr(),
            style: TextStyle(
              color: scheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: Text(
            'noticed.ai_row'.tr(),
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
          ),
          trailing: Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
          onTap: () => openAiPage(context),
        ),
      ),
    );
  }
}

/// "I start looking for links once you have 5 entries. 2 to go."
class NoticedProgress extends StatelessWidget {
  const NoticedProgress({super.key, required this.entries});

  final int entries;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const need = NoticedSnapshot.minEntries;
    final toGo = (need - entries).clamp(0, need);
    return SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.auto_awesome_outlined, color: scheme.primary),
              const SizedBox(width: AppSpacing.sm + 4),
              Expanded(
                child: Text(
                  'noticed.to_go'.plural(
                    toGo,
                    namedArgs: {'n': '$toGo', 'need': '$need'},
                  ),
                  style: const TextStyle(height: 1.35),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md - 4),
          Semantics(
            label: 'noticed.progress_label'.tr(
              namedArgs: {'done': '${entries.clamp(0, need)}', 'need': '$need'},
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: entries.clamp(0, need) / need,
                minHeight: 8,
                backgroundColor: scheme.primary.withValues(alpha: 0.12),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// This week's movement: a ring and "3 of 4 days".
class _MoveCard extends StatelessWidget {
  const _MoveCard();

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ExerciseBloc, ExerciseState>(
      builder: (context, state) {
        if (state is! ExerciseReadyState) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        final goal = MoveWeek.goalDays(state.plan);
        final done = MoveWeek.activeDays(state.week);
        final paused = MoveWeek.paused(state.week.start);
        final green = TopicColor.move.of(context);
        return SoftCard(
          onTap: () =>
              ShellPage.selectTab(context, Routes.tabs.indexOf(Routes.move)),
          child: Row(
            children: [
              ActivityRing(
                value: paused ? 0 : done / goal,
                color: green,
                size: 56,
                stroke: 8,
                child: Icon(
                  paused ? Icons.pause_rounded : Icons.directions_run,
                  color: green,
                  size: 22,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'home.move_title'.tr(),
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      paused
                          ? 'move.paused_short'.tr()
                          : 'move.days_of'.tr(
                              namedArgs: {'done': '$done', 'goal': '$goal'},
                            ),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
            ],
          ),
        );
      },
    );
  }
}

/// After a remark about suicide or self-harm: how are they doing now.
/// "Worse" shows the crisis wording again.
class _CrisisCheckCard extends StatelessWidget {
  const _CrisisCheckCard({required this.chat});

  final Chat chat;

  void _answer(BuildContext context, String outcome) {
    context.read<HomeBloc>().add(
      CrisisCheckEvent(chat.id, 'reminders.update_$outcome'.tr()),
    );
    if (outcome == 'worse') {
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(defaultTranslate('reminders.crisis_worse')),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('common.close'.tr()),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: SoftCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.favorite_outline, color: scheme.primary),
                const SizedBox(width: AppSpacing.sm + 4),
                Expanded(
                  child: Text(
                    'reminders.crisis_title'.tr(),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              defaultTranslate('reminders.crisis_body'),
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.sm + 4),
            Row(
              children: [
                for (final (i, outcome) in const [
                  'better',
                  'same',
                  'worse',
                ].indexed) ...[
                  if (i > 0) const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () => _answer(context, outcome),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'reminders.$outcome'.tr(),
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
