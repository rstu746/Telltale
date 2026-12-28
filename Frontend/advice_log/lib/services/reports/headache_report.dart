import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/packs/migraine.dart';
import 'package:advice_log/services/reports/specialist_report.dart';
import 'package:advice_log/services/translator.dart';
import 'package:intl/intl.dart';

/// The headache report for a neurologist or headache nurse: page 1 is a
/// calendar per month and four numbers; then the attacks, the days with
/// acute medicine, dated aura and other signs, the cycle link (only when
/// the pattern finder passed one) and what the user mentioned on headache
/// days, as counts.
class HeadacheReport {
  HeadacheReport({Translate? translate}) : _t = translate ?? defaultTranslate;

  final Translate _t;

  SpecialistReport build(ReportInput input) {
    final lang = input.languageCode;
    final w = ReportWriter(_t, lang);
    final s = HeadacheStats.of(
      entries: input.entries,
      textOf: input.textOf,
      from: input.from,
      to: input.to,
      doses: input.doses,
      medicines: input.medicines,
    );
    final title = _t('reports2.h_title');
    w.head(title, input);

    // Page 1: the calendar, a month at a time.
    final acute = s.anyAcuteDays;
    String cell(DateTime d) {
      final marks = [
        if (s.migraineDays.contains(d))
          _t('reports2.h_mark_migraine')
        else if (s.headacheDays.contains(d))
          _t('reports2.h_mark_headache'),
        if (acute.contains(d)) _t('reports2.h_mark_acute'),
        if (s.periodDays.contains(d)) _t('reports2.h_mark_period'),
      ];
      return marks.isEmpty ? '${d.day}' : '${d.day} ${marks.join()}';
    }

    final monday = DateTime(2024, 1, 1);
    final header = [
      for (var i = 0; i < 7; i++)
        DateFormat.E(lang).format(Days.add(monday, i)),
    ];
    for (
      var m = DateTime(s.from.year, s.from.month);
      !m.isAfter(s.to);
      m = DateTime(m.year, m.month + 1)
    ) {
      final first = m.isBefore(s.from) ? s.from : m;
      final end = DateTime(m.year, m.month + 1, 0);
      final last = end.isAfter(s.to) ? s.to : end;
      final rows = <List<String>>[];
      var week = List.filled(7, '');
      for (var d = first; !d.isAfter(last); d = Days.add(d, 1)) {
        week[d.weekday - 1] = cell(d);
        if (d.weekday == DateTime.sunday) {
          rows.add(week);
          week = List.filled(7, '');
        }
      }
      if (week.any((c) => c.isNotEmpty)) rows.add(week);
      w.table(
        _t(
          'reports2.h_calendar',
          args: {'month': DateFormat.yMMMM(lang).format(m)},
        ),
        _t('reports2.h_calendar_note'),
        header,
        rows,
        calendar: true,
      );
    }

    // The four numbers.
    w.heading(_t('reports2.h_numbers'));
    final total = '${s.spanDays}';
    w
      ..line(
        _t(
          'reports2.h_migraine_days',
          args: {'n': '${s.migraineDays.length}', 'total': total},
        ),
      )
      ..line(
        _t(
          'reports2.h_headache_days',
          args: {'n': '${s.headacheDays.length}', 'total': total},
        ),
      )
      ..line(
        _t(
          'reports2.h_acute_days',
          args: {'n': '${acute.length}', 'total': total},
        ),
      )
      ..line(_t('reports2.h_attack_count', args: {'n': '${s.attacks.length}'}));

    // The attacks.
    w.heading(_t('reports2.h_attacks'));
    if (s.attacks.isEmpty) {
      w.note(_t('reports2.none'));
    } else {
      for (final a in s.attacks) {
        final worst = a.worst == null
            ? _t('reports2.h_no_score')
            : _t('reports2.h_worst', args: {'n': '${a.worst}'});
        w.line(
          a.days == 1
              ? _t(
                  'reports2.h_attack_one',
                  args: {'start': w.shortDate(a.start), 'worst': worst},
                )
              : _t(
                  'reports2.h_attack_line',
                  args: {
                    'start': w.shortDate(a.start),
                    'end': w.shortDate(a.end),
                    'days': '${a.days}',
                    'worst': worst,
                  },
                ),
        );
      }
      if (s.features.isNotEmpty) {
        final parts = [
          for (final f in ['nausea', 'vomiting', 'light', 'sound'])
            if (s.features[f] case final n?)
              _t('reports2.h_feature_$f', args: {'n': '$n'}),
        ];
        w.note(_t('reports2.h_features', args: {'list': parts.join(', ')}));
      }
    }

    // Acute medicine, by name, as the user marked or wrote it.
    w.heading(_t('reports2.h_acute'));
    if (acute.isEmpty) {
      w.note(_t('reports2.none'));
    } else {
      final names = s.acuteDays.keys.toList()..sort();
      for (final name in names) {
        w.line(
          _t(
            'reports2.h_acute_line',
            args: {'name': name, 'n': '${s.acuteDays[name]!.length}'},
          ),
        );
      }
      w.note(_t('reports2.h_acute_note'));
    }

    // Aura and new neurological signs, dated.
    if (s.neuro.isNotEmpty) {
      w.heading(_t('reports2.h_neuro'));
      for (final (d, kind) in s.neuro) {
        w.line('${w.date(d)}: ${_t('reports2.h_neuro_$kind')}');
      }
    }

    // The cycle, only when the pattern finder passed it.
    if (input.cycleFindings.isNotEmpty) {
      w.heading(_t('reports2.h_cycle'));
      for (final f in input.cycleFindings) {
        w.line(f);
      }
    }

    // Triggers the user named on headache days.
    if (s.mentioned.isNotEmpty) {
      w.heading(_t('reports2.h_mentioned'));
      final sorted = s.mentioned.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      for (final e in sorted) {
        w.line(
          _t(
            'reports2.h_mentioned_line',
            args: {'what': _t('patterns.mention_${e.key}'), 'n': '${e.value}'},
          ),
        );
      }
      w.note(_t('reports2.h_mentioned_note'));
    }

    w.trackers(input);
    return SpecialistReport(
      type: SpecialistReportType.headache,
      title: title,
      text: w.finish(),
      footer: w.footer,
      tables: w.tables,
    );
  }
}
