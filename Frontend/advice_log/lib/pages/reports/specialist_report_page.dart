import 'package:advice_log/pages/report/widgets/report_preview.dart';
import 'package:advice_log/pages/plus/plus_page.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/access.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/packs/packs.dart';
import 'package:advice_log/services/patterns/pattern_finder.dart';
import 'package:advice_log/services/reports/blood_pressure_report.dart';
import 'package:advice_log/services/reports/headache_report.dart';
import 'package:advice_log/services/reports/medicines_card.dart';
import 'package:advice_log/services/reports/specialist_report.dart';
import 'package:advice_log/services/share_files.dart';
import 'package:advice_log/theme.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

/// The specialist reports on the Visit tab: one card per report type.
/// The headache and blood pressure reports need a plan; the medicines card
/// is for any doctor and stays free.
class SpecialistReportsCard extends StatelessWidget {
  const SpecialistReportsCard({super.key, this.margin});

  final EdgeInsetsGeometry? margin;

  static bool needsPlan(SpecialistReportType t) =>
      t != SpecialistReportType.medicines;

  /// The report types, a chosen pack's report first; the others stay
  /// reachable.
  static List<SpecialistReportType> types() {
    final chosen = Packs.chosen();
    return [
      if (chosen.contains(PackId.migraine)) SpecialistReportType.headache,
      if (chosen.contains(PackId.bloodPressure))
        SpecialistReportType.bloodPressure,
      SpecialistReportType.medicines,
      if (!chosen.contains(PackId.migraine)) SpecialistReportType.headache,
      if (!chosen.contains(PackId.bloodPressure))
        SpecialistReportType.bloodPressure,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: margin,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        leading: Icon(Icons.folder_shared_outlined, color: scheme.primary),
        title: Text(
          'reports2.list_title'.tr(),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text([for (final t in types()) _name(t).tr()].join(' · ')),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => const SpecialistReportsPage(),
          ),
        ),
      ),
    );
  }

  static String _name(SpecialistReportType t) => switch (t) {
    SpecialistReportType.headache => 'reports2.headache_name',
    SpecialistReportType.bloodPressure => 'reports2.bp_name',
    SpecialistReportType.medicines => 'reports2.medicines_name',
  };

  static String _sub(SpecialistReportType t) => switch (t) {
    SpecialistReportType.headache => 'reports2.headache_sub',
    SpecialistReportType.bloodPressure => 'reports2.bp_sub',
    SpecialistReportType.medicines => 'reports2.medicines_sub',
  };

  static Future<void> open(BuildContext context, SpecialistReportType t) async {
    if (needsPlan(t) && !Access.has) {
      final ok = await showPlus(context, reason: _name(t).tr());
      if (!ok || !context.mounted) return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => SpecialistReportPage(type: t)),
    );
  }
}

/// The specialist reports, one row each.
class SpecialistReportsPage extends StatelessWidget {
  const SpecialistReportsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text('reports2.list_title'.tr())),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          for (final t in SpecialistReportsCard.types())
            Card(
              child: ListTile(
                leading: Icon(switch (t) {
                  SpecialistReportType.headache =>
                    Icons.calendar_month_outlined,
                  SpecialistReportType.bloodPressure =>
                    Icons.monitor_heart_outlined,
                  SpecialistReportType.medicines => Icons.medication_outlined,
                }, color: scheme.primary),
                title: Text(SpecialistReportsCard._name(t).tr()),
                subtitle: Text(SpecialistReportsCard._sub(t).tr()),
                trailing: SpecialistReportsCard.needsPlan(t) && !Access.has
                    ? const Icon(Icons.lock_outline)
                    : const Icon(Icons.chevron_right),
                onTap: () => SpecialistReportsCard.open(context, t),
              ),
            ),
        ],
      ),
    );
  }
}

class SpecialistReportPage extends StatefulWidget {
  const SpecialistReportPage({super.key, required this.type});

  final SpecialistReportType type;

  @override
  State<SpecialistReportPage> createState() => _SpecialistReportPageState();
}

class _SpecialistReportPageState extends State<SpecialistReportPage> {
  int _months = 3;
  SpecialistReport? _report;

  @override
  void initState() {
    super.initState();
    _months = widget.type == SpecialistReportType.bloodPressure ? 1 : 3;
    // The language is known once the page is in place.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _build();
    });
  }

  Future<void> _build() async {
    final lang = context.locale.languageCode;
    final chats = getIt<ChatRepository>();
    final meds = getIt<MedicineRepository>();
    final trackers = getIt<TrackerRepository>();
    final today = Days.start(clock.now());
    final from = DateTime(today.year, today.month - _months, today.day + 1);
    final entries = await chats.getAllChats();
    var cycle = const <String>[];
    if (widget.type == SpecialistReportType.headache) {
      try {
        final run = await PatternFinder.run(
          chats: chats,
          checkIns: getIt<CheckInRepository>(),
          locale: lang,
        );
        cycle = [
          for (final f in run.patterns(complaint: 'headache'))
            if (f.count.isCycle) run.words.sentence(f),
        ];
      } catch (_) {
        // Without the pattern finder the report has no cycle section.
      }
    }
    final input = ReportInput(
      entries: entries,
      textOf: chats.userWords,
      from: from,
      to: today,
      today: today,
      languageCode: lang,
      medicines: meds.all(),
      doses: meds.doses(),
      use: meds.use(from, today.add(const Duration(days: 1))),
      trackers: trackers.all(),
      trackerValues: trackers.values(),
      cycleFindings: cycle,
    );
    final report = switch (widget.type) {
      SpecialistReportType.headache => HeadacheReport().build(input),
      SpecialistReportType.bloodPressure => BloodPressureReport().build(input),
      SpecialistReportType.medicines => MedicinesCard().build(input),
    };
    if (mounted) setState(() => _report = report);
  }

  Future<void> _share({required bool pdf}) async {
    final r = _report;
    if (r == null) return;
    if (!pdf) {
      await SharePlus.instance.share(
        ShareParams(text: r.text, subject: r.title),
      );
      return;
    }
    final bytes = await r.pdf();
    final file = await ShareFiles.file(r.fileName);
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/pdf')],
        subject: r.title,
      ),
    );
    await ShareFiles.clear();
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    return Scaffold(
      appBar: AppBar(title: Text(r?.title ?? '')),
      body: r == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                if (widget.type != SpecialistReportType.medicines)
                  Wrap(
                    spacing: AppSpacing.sm,
                    children: [
                      for (final (m, key) in const [
                        (1, 'reports2.span_1m'),
                        (3, 'reports2.span_3m'),
                        (6, 'reports2.span_6m'),
                      ])
                        ChoiceChip(
                          label: Text(key.tr()),
                          selected: _months == m,
                          onSelected: (_) {
                            setState(() {
                              _months = m;
                              _report = null;
                            });
                            _build();
                          },
                        ),
                    ],
                  ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => _share(pdf: true),
                        icon: const Icon(Icons.picture_as_pdf_outlined),
                        label: Text('reports2.share_pdf'.tr()),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _share(pdf: false),
                        icon: const Icon(Icons.notes_outlined),
                        label: Text('reports2.share_text'.tr()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: ReportPreview(text: r.text, tables: r.tables),
                  ),
                ),
              ],
            ),
    );
  }
}
