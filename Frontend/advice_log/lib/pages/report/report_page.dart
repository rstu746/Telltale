import 'package:advice_log/services/body_map/body_figures.dart';
import 'package:advice_log/services/translator.dart';
import 'package:advice_log/services/plan_moments.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/pages/appointment/appointment_prep_page.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/formatters.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:advice_log/services/report_pdf.dart';
import 'package:advice_log/services/share_files.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:share_plus/share_plus.dart';
import 'bloc/report_bloc.dart';
import 'widgets/focus_section.dart';
import 'widgets/report_preview.dart';
import 'widgets/report_review.dart';

/// Builds a shareable summary of entries for a doctor's visit.
class ReportPage extends StatelessWidget {
  const ReportPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => ReportBloc(
        getIt<ChatRepository>(),
        getIt<CheckInRepository>(),
        getIt<SettingsRepository>(),
        health: getIt<HealthRepository>(),
      )..add(InitReportEvent(locale: context.locale.toString())),
      child: Scaffold(
        appBar: AppBar(title: Text('report.title'.tr())),
        body: BlocBuilder<ReportBloc, ReportState>(
          builder: (context, state) => switch (state) {
            ReportReadyState() => _ReportView(state: state),
            _ => const Center(child: CircularProgressIndicator()),
          },
        ),
      ),
    );
  }
}

class _ReportView extends StatelessWidget {
  const _ReportView({required this.state});

  final ReportReadyState state;

  static const _presets = [ReportBloc.sinceVisit, 30, 90, null];

  Future<void> _pickRange(BuildContext context) async {
    final bloc = context.read<ReportBloc>();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      initialDateRange: DateTimeRange(
        start: state.options.from,
        end: state.options.to,
      ),
    );
    if (range == null || !context.mounted) return;
    bloc.add(SetReportRangeEvent(range.start, range.end));
  }

  /// Share as a PDF (to print, email or save) or as text (to paste).
  Future<void> _share(BuildContext context) async {
    final asPdf = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                0,
                AppSpacing.md,
                AppSpacing.sm,
              ),
              child: Text(
                'report.share_title'.tr(),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: Text('report.share_pdf'.tr()),
              subtitle: Text('report.share_pdf_body'.tr()),
              onTap: () => Navigator.of(context).pop(true),
            ),
            ListTile(
              leading: const Icon(Icons.notes),
              title: Text('report.share_text'.tr()),
              subtitle: Text('report.share_text_body'.tr()),
              onTap: () => Navigator.of(context).pop(false),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      ),
    );
    if (asPdf == null || !context.mounted) return;
    // What goes in is checked first; removing only changes the report.
    if (!await ReportReviewSheet.show(
          context,
          doneLabel: 'report.share'.tr(),
        ) ||
        !context.mounted) {
      return;
    }
    if (!await _allowed(context) || !context.mounted) return;
    // The text after the review: the state has been rebuilt.
    final bloc = context.read<ReportBloc>();
    final current = bloc.state is ReportReadyState
        ? bloc.state as ReportReadyState
        : state;
    if (!asPdf) {
      await SharePlus.instance.share(
        ShareParams(text: current.text, subject: 'report.doc_title'.tr()),
      );
      return;
    }
    final bytes = await ReportPdf.build(
      current.text,
      tables: current.tables,
      footer: 'report.pdf_footer'.tr(),
      newPageBefore: current.pageTwoHeading,
      extras: {
        if (current.figures.isNotEmpty)
          ReportPdf.clean(current.figuresHeading).trim(): await BodyFigures.pdf(
            current.figures,
            defaultTranslate,
          ),
      },
    );
    final day = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final file = await ShareFiles.file('${'report.pdf_file'.tr()}-$day.pdf');
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/pdf')],
        subject: 'report.doc_title'.tr(),
      ),
    );
    await ShareFiles.clear();
  }

  /// A GP report of what was written can always be copied or shared,
  /// trial or not; it is counted for the end-of-trial summary.
  Future<bool> _allowed(BuildContext context) async {
    await PlanMoments.countReport();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bloc = context.read<ReportBloc>();

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              0,
              AppSpacing.md,
              AppSpacing.md,
            ),
            children: [
              Text(
                'report.intro'.tr(),
                style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
              ),
              const SizedBox(height: AppSpacing.md),
              // What to raise goes at the top of the report.
              AppointmentPrepCard(
                margin: const EdgeInsets.only(bottom: AppSpacing.md),
                onClosed: () => bloc.add(RefreshReportEvent()),
              ),
              Text(
                'report.period'.tr(),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: [
                  for (final days in _presets)
                    ChoiceChip(
                      label: Text(
                        days == null
                            ? 'report.all'.tr()
                            : days == ReportBloc.sinceVisit
                            ? (state.lastVisit == null
                                  ? 'gp.since_start'.tr()
                                  : 'gp.since_visit'.tr())
                            : 'insights.days'.tr(namedArgs: {'days': '$days'}),
                      ),
                      selected: state.presetDays == days,
                      onSelected: (_) => bloc.add(SetReportPeriodEvent(days)),
                    ),
                  ChoiceChip(
                    avatar: const Icon(Icons.date_range, size: 18),
                    label: Text(
                      state.presetDays == -1
                          ? '${Formatters.shortDate(context, state.options.from)} – ${Formatters.shortDate(context, state.options.to)}'
                          : 'report.custom'.tr(),
                    ),
                    selected: state.presetDays == -1,
                    onSelected: (_) => _pickRange(context),
                  ),
                ],
              ),
              // Only some complaints, saved under a name (Plus).
              FocusSection(state: state),
              // A focus replaces the categories: one or the other.
              if (state.availableDomains.length > 1 &&
                  state.options.focus == null) ...[
                const SizedBox(height: AppSpacing.sm),
                // A dozen chips pushed the summary down: they open on tap,
                // the row says what is chosen ("All" or "3 chosen").
                Theme(
                  data: Theme.of(
                    context,
                  ).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(
                      bottom: AppSpacing.sm,
                    ),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    title: Text(
                      'report.domains'.tr(),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      state.options.domains.isEmpty
                          ? 'report.domains_all'.tr()
                          : 'report.domains_some'.tr(
                              namedArgs: {
                                'n': '${state.options.domains.length}',
                              },
                            ),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                    children: [
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.sm,
                        children: [
                          for (final domain in state.availableDomains)
                            FilterChip(
                              avatar: Icon(
                                domain.icon,
                                size: 16,
                                color: domain.color,
                              ),
                              label: Text(domain.labelKey.tr()),
                              selected: state.options.domains.contains(domain),
                              onSelected: (_) =>
                                  bloc.add(ToggleReportDomainEvent(domain)),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'report.domains_hint'.tr(),
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('report.include_checkins'.tr()),
                value: state.options.includeCheckIns,
                onChanged: (_) => bloc.add(ToggleReportCheckInsEvent()),
              ),
              if (state.hasDeviceData)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('report.include_device'.tr()),
                  subtitle: Text('report.include_device_body'.tr()),
                  value: state.options.includeDeviceData,
                  onChanged: (_) => bloc.add(ToggleReportDeviceDataEvent()),
                ),
              const SizedBox(height: AppSpacing.sm),
              // What to check before sharing: unsure entries, urgent
              // advice, and own words (opt-in).
              Card(
                child: ListTile(
                  leading: Icon(
                    Icons.fact_check_outlined,
                    color: scheme.primary,
                  ),
                  title: Text('gp.review_open'.tr()),
                  subtitle: state.toCheck == 0
                      ? null
                      : Text(
                          'gp.review_open_body'.plural(
                            state.toCheck,
                            namedArgs: {'count': '${state.toCheck}'},
                          ),
                        ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => ReportReviewSheet.show(context),
                ),
              ),
              _SummaryCard(state: state),
              if (state.hasModel && state.missingSummaries > 0)
                Card(
                  child: ListTile(
                    leading: state.isGenerating
                        ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(Icons.auto_awesome, color: scheme.primary),
                    title: Text('report.ai_summaries'.tr()),
                    subtitle: Text(
                      'report.ai_summaries_body'.plural(state.missingSummaries),
                    ),
                    onTap: state.isGenerating
                        ? null
                        : () => bloc.add(
                            GenerateReportSummariesEvent(
                              context.locale.languageCode,
                            ),
                          ),
                  ),
                ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Text(
                    'report.preview'.tr(),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  Text(
                    'report.doc_entries'.plural(
                      state.entries.length,
                      namedArgs: {'count': '${state.entries.length}'},
                    ),
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  // Laid out like the PDF; copy and share send the text.
                  child: ReportPreview(text: state.text, tables: state.tables),
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.all(AppSpacing.md - 4),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      if (!await ReportReviewSheet.show(
                            context,
                            doneLabel: 'report.copy'.tr(),
                          ) ||
                          !context.mounted) {
                        return;
                      }
                      if (!await _allowed(context) || !context.mounted) return;
                      final bloc = context.read<ReportBloc>();
                      final text = switch (bloc.state) {
                        final ReportReadyState s => s.text,
                        _ => state.text,
                      };
                      await Clipboard.setData(ClipboardData(text: text));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('common.copied'.tr())),
                      );
                    },
                    icon: const Icon(Icons.copy),
                    label: Text('report.copy'.tr()),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm + 4),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    onPressed: () => _share(context),
                    icon: const Icon(Icons.ios_share),
                    label: Semantics(
                      label: 'report.share_title'.tr(),
                      excludeSemantics: true,
                      child: Text('report.share'.tr()),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Summary of the whole period: the app's own text, or the on-device AI's.
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.state});

  final ReportReadyState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bloc = context.read<ReportBloc>();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  state.summaryByAi ? Icons.auto_awesome : Icons.summarize,
                  color: scheme.primary,
                  size: 20,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  'report.summary'.tr(),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            if (state.aiDraft case final draft?)
              _DraftEditor(key: ValueKey(draft), draft: draft)
            else
              SelectableText(
                state.summary,
                style: const TextStyle(height: 1.4),
              ),
            if (state.summaryFailed) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                'gp.draft_failed'.tr(),
                style: TextStyle(fontSize: 12, color: scheme.error),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            Text(
              state.summaryByAi
                  ? 'report.summary_ai'.tr()
                  : 'report.summary_local'.tr(),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            if (state.canAiSummary || state.summaryByAi) ...[
              const SizedBox(height: AppSpacing.sm),
              Align(
                alignment: Alignment.centerRight,
                child: state.isWritingSummary
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Text('report.summary_writing'.tr()),
                        ],
                      )
                    : state.summaryByAi
                    ? TextButton(
                        onPressed: () => bloc.add(UseLocalSummaryEvent()),
                        child: Text('report.summary_use_local'.tr()),
                      )
                    : FilledButton.tonalIcon(
                        onPressed: () => bloc.add(
                          WriteAiSummaryEvent(context.locale.languageCode),
                        ),
                        icon: const Icon(Icons.auto_awesome, size: 18),
                        label: Text('report.summary_write_ai'.tr()),
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The checked AI draft, for the user to read and edit before it goes in
/// the report.
class _DraftEditor extends StatefulWidget {
  const _DraftEditor({super.key, required this.draft});

  final String draft;

  @override
  State<_DraftEditor> createState() => _DraftEditorState();
}

class _DraftEditorState extends State<_DraftEditor> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.draft,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bloc = context.read<ReportBloc>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'gp.draft_title'.tr(),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          controller: _controller,
          minLines: 3,
          maxLines: 10,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        const SizedBox(height: 4),
        Text(
          'gp.draft_note'.tr(),
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          children: [
            FilledButton(
              onPressed: () => bloc.add(UseAiDraftEvent(_controller.text)),
              child: Text('gp.draft_use'.tr()),
            ),
            TextButton(
              onPressed: () => bloc.add(UseLocalSummaryEvent()),
              child: Text('report.summary_use_local'.tr()),
            ),
          ],
        ),
      ],
    );
  }
}
