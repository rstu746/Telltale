import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/reports/specialist_report.dart';
import 'package:advice_log/services/translator.dart';

/// The medicines card: the current medicines as the user entered them,
/// labelled patient-reported, with how often an as-needed medicine was
/// taken lately and what was stopped in the last 90 days.
class MedicinesCard {
  MedicinesCard({Translate? translate}) : _t = translate ?? defaultTranslate;

  final Translate _t;

  SpecialistReport build(ReportInput input) {
    final w = ReportWriter(_t, input.languageCode);
    final title = _t('reports2.m_title');
    w.head(title, input, coverage: false);
    w.note(_t('reports2.patient_reported'));

    final current = [
      for (final m in input.medicines)
        if (m.isActive) m,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final recent = Days.add(Days.start(input.today), -29);
    final daysTaken = <String, Set<DateTime>>{};
    for (final d in input.doses) {
      if (d.at.isBefore(recent)) continue;
      daysTaken.putIfAbsent(d.medicineId, () => {}).add(Days.start(d.at));
    }

    w.heading(_t('reports2.m_current'));
    if (current.isEmpty) w.note(_t('reports2.none'));
    for (final m in current) {
      final parts = <String>[
        _t(
          m.kind == MedicineKind.asNeeded
              ? 'reports2.m_as_needed'
              : 'reports2.m_scheduled',
        ),
        if (m.kind == MedicineKind.scheduled && m.times.isNotEmpty)
          _t('reports2.m_times', args: {'times': m.times.join(', ')}),
        if (m.kind == MedicineKind.asNeeded)
          _t(
            'reports2.m_recent',
            args: {'n': '${daysTaken[m.id]?.length ?? 0}'},
          ),
        if (m.reason.trim().isNotEmpty)
          _t('reports2.m_reason', args: {'reason': m.reason.trim()}),
        _t('reports2.m_since', args: {'date': w.date(m.added)}),
      ];
      w.line('${m.label}: ${parts.join('; ')}');
    }

    final cutoff = Days.add(Days.start(input.today), -90);
    final stopped = [
      for (final m in input.medicines)
        if (m.stopped case final s? when !s.isBefore(cutoff)) m,
    ];
    if (stopped.isNotEmpty) {
      w.heading(_t('reports2.m_stopped'));
      for (final m in stopped) {
        w.line(
          _t(
            'reports2.m_stopped_line',
            args: {'name': m.label, 'date': w.date(m.stopped!)},
          ),
        );
      }
    }

    return SpecialistReport(
      type: SpecialistReportType.medicines,
      title: title,
      text: w.finish(),
      footer: w.footer,
      tables: w.tables,
    );
  }
}
