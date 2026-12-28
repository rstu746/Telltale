import 'package:advice_log/pages/chat/chat_page.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/empty_state.dart';
import 'package:advice_log/widgets/patterns_over_time.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'bloc/symptoms_bloc.dart';

/// Every symptom mentioned in a period: per complaint, searchable, in the
/// user's own words, with what the app counted and the patterns it found
/// over time.
class SymptomsPage extends StatelessWidget {
  const SymptomsPage({super.key, this.days});

  /// The period to open with (Insights passes its own).
  final int? days;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => SymptomsBloc(
        getIt<ChatRepository>(),
        getIt<CheckInRepository>(),
        health: getIt.isRegistered<HealthRepository>()
            ? getIt<HealthRepository>()
            : null,
        translate: (key, {args}) => key.tr(namedArgs: args),
        locale: context.locale.toString(),
      )..add(LoadSymptomsEvent(days: days)),
      child: Scaffold(
        appBar: AppBar(title: Text('symptoms.title'.tr())),
        body: BlocBuilder<SymptomsBloc, SymptomsState>(
          builder: (context, state) => switch (state) {
            SymptomsReadyState() => _SymptomsView(state: state),
            _ => const Center(child: CircularProgressIndicator()),
          },
        ),
      ),
    );
  }
}

/// "Nausea (urgent-help message shown)" → "Nausea", for the urgent filter
/// chip.
String _urgentName(String label) {
  final suffix = ' (${'complaints.alarm_suffix'.tr()})';
  return label.endsWith(suffix)
      ? label.substring(0, label.length - suffix.length)
      : label;
}

class _SymptomsView extends StatelessWidget {
  const _SymptomsView({required this.state});

  final SymptomsReadyState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final log = state.log;
    final shown = state.shown;
    final bloc = context.read<SymptomsBloc>();
    final date = DateFormat.yMMMd(context.locale.toString());

    // Entries grouped by day, newest first.
    final byDay = <DateTime, List<SymptomMention>>{};
    for (final m in shown) {
      (byDay[DateTime(m.at.year, m.at.month, m.at.day)] ??= []).add(m);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.xl,
      ),
      children: [
        // One row each for the period and the complaints, scrolling
        // sideways, so the first finding is on screen.
        _ChipRow(
          children: [
            for (final days in const [7, 30, 90, 365])
              ChoiceChip(
                label: Text(
                  days == 365
                      ? 'symptoms.year'.tr()
                      : 'insights.days'.tr(namedArgs: {'days': '$days'}),
                ),
                selected: state.presetDays == days,
                onSelected: (_) => bloc.add(LoadSymptomsEvent(days: days)),
              ),
            ChoiceChip(
              avatar: const Icon(Icons.date_range, size: 16),
              label: Text(
                state.presetDays == null
                    ? '${date.format(log.from)} – ${date.format(log.to)}'
                    : 'symptoms.dates'.tr(),
              ),
              selected: state.presetDays == null,
              onSelected: (_) => _pickDates(context, bloc),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: 'symptoms.search'.tr(),
            isDense: true,
            border: const OutlineInputBorder(),
          ),
          textInputAction: TextInputAction.search,
          onChanged: (q) => bloc.add(SearchSymptomsEvent(q)),
        ),
        const SizedBox(height: AppSpacing.sm),
        if (log.complaints.isNotEmpty)
          _ChipRow(
            children: [
              ChoiceChip(
                label: Text(
                  'symptoms.all'.tr(namedArgs: {'n': '${log.mentions.length}'}),
                ),
                selected: state.selected == null,
                onSelected: (_) => bloc.add(SelectSymptomEvent(null)),
              ),
              for (final c in log.complaints)
                ChoiceChip(
                  // Urgent advice reads as a warning, not a long
                  // "(urgent-help message shown)" name: "Urgent: Nausea · 1".
                  avatar: c.key.startsWith('alarm|')
                      ? Icon(
                          Icons.warning_amber_rounded,
                          size: 18,
                          color: scheme.tertiary,
                        )
                      : null,
                  label: Text(
                    c.key.startsWith('alarm|')
                        ? '${'symptoms.urgent_chip'.tr(namedArgs: {'name': _urgentName(c.label)})} · ${c.count}'
                        : '${c.label} · ${c.count}',
                  ),
                  selected: state.selected == c.key,
                  onSelected: (_) => bloc.add(SelectSymptomEvent(c.key)),
                ),
            ],
          ),
        if (log.mentions.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xl),
            child: EmptyState(
              icon: Icons.healing_outlined,
              title: 'symptoms.empty_title'.tr(),
              subtitle: 'symptoms.empty_body'.tr(),
            ),
          )
        else ...[
          const SizedBox(height: AppSpacing.md),
          _PatternsCard(state: state),
          const SizedBox(height: AppSpacing.md),
          Text(
            'symptoms.entries'.plural(shown.length),
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: scheme.onSurfaceVariant,
            ),
          ),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
              child: Text(
                'symptoms.no_match'.tr(),
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ),
          for (final day in byDay.entries) ...[
            Padding(
              padding: const EdgeInsets.only(
                top: AppSpacing.md,
                bottom: AppSpacing.xs,
              ),
              child: Text(
                DateFormat.MMMMEEEEd(context.locale.toString()).format(day.key),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (final m in day.value) _MentionTile(mention: m, log: log),
          ],
        ],
      ],
    );
  }

  Future<void> _pickDates(BuildContext context, SymptomsBloc bloc) async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
      initialDateRange: DateTimeRange(start: state.log.from, end: now),
    );
    if (range == null || !context.mounted) return;
    bloc.add(
      LoadSymptomsEvent(
        from: range.start,
        to: DateTime(range.end.year, range.end.month, range.end.day, 23, 59),
      ),
    );
  }
}

/// What the app counted in the period, then the patterns over time.
class _PatternsCard extends StatelessWidget {
  const _PatternsCard({required this.state});

  final SymptomsReadyState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final findings = state.findings;
    final name = state.selected == null
        ? null
        : state.log.nameOf(state.selected!);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.hub_outlined, color: scheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    name == null
                        ? 'symptoms.patterns_all'.tr()
                        : 'symptoms.patterns_for'.tr(namedArgs: {'name': name}),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'symptoms.counted_note'.tr(),
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final f in findings) _Bullet(f),
            // Only this period: patterns over a longer time are below.
            if (findings.length <= 1)
              Text(
                findings.isEmpty
                    ? 'symptoms.few'.tr()
                    : 'symptoms.few_more'.tr(),
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            const Divider(height: AppSpacing.lg),
            PatternsOverTime(
              run: state.finder,
              complaint: state.selected,
              onAddHunch: (h) =>
                  context.read<SymptomsBloc>().add(AddHunchEvent(h)),
              onRemoveHunch: (h) =>
                  context.read<SymptomsBloc>().add(RemoveHunchEvent(h)),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '•  ',
          style: TextStyle(color: Theme.of(context).colorScheme.primary),
        ),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

/// One entry: when, which complaints, how bad, and what the user wrote.
class _MentionTile extends StatelessWidget {
  const _MentionTile({required this.mention, required this.log});

  final SymptomMention mention;
  final SymptomLog log;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final m = mention;
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.of(context).pushNamed(
          Routes.chat.path,
          arguments: ChatPageArgs(chatId: m.entry.id),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm + 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    DateFormat.Hm(context.locale.toString()).format(m.at),
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final k in m.keys)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: k.startsWith('alarm|')
                                  ? scheme.tertiaryContainer
                                  : scheme.primaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            // The rating sits with the complaint it was
                            // given for, on the user's own 0-10 scale.
                            child: Text(
                              m.severityOf(k) == null
                                  ? log.nameOf(k)
                                  : '${log.nameOf(k)} · ${m.severityOf(k)}/10',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: k.startsWith('alarm|')
                                    ? scheme.onTertiaryContainer
                                    : scheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (m.text.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(m.text, maxLines: 4, overflow: TextOverflow.ellipsis),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Chips in one row that scrolls sideways; grows with the text size.
class _ChipRow extends StatelessWidget {
  const _ChipRow({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        children: [
          for (final (i, c) in children.indexed)
            Padding(
              padding: EdgeInsets.only(
                right: i == children.length - 1 ? 0 : AppSpacing.sm,
              ),
              child: c,
            ),
        ],
      ),
    );
  }
}
