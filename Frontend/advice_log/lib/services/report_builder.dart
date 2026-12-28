import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/entry_corrections.dart';
import 'package:advice_log/services/local_format.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/medicine_mentions.dart';
import 'package:advice_log/services/gp_report.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/report_focus.dart';
import 'package:advice_log/services/tracker_stats.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/services/translator.dart';
import 'package:intl/intl.dart';

class ReportOptions {
  final DateTime from;
  final DateTime to;

  /// Empty means all domains.
  final Set<HealthDomain> domains;
  final bool includeCheckIns;

  /// Averages from Apple Health / Health Connect, when imported.
  final bool includeDeviceData;

  /// Only some complaints ("For the physio"); null: the full report.
  final ReportFocus? focus;

  const ReportOptions({
    required this.from,
    required this.to,
    this.domains = const {},
    this.includeCheckIns = true,
    this.includeDeviceData = true,
    this.focus,
  });

  ReportOptions copyWith({
    DateTime? from,
    DateTime? to,
    Set<HealthDomain>? domains,
    bool? includeCheckIns,
    bool? includeDeviceData,
    ReportFocus? Function()? focus,
  }) => ReportOptions(
    from: from ?? this.from,
    to: to ?? this.to,
    domains: domains ?? this.domains,
    includeCheckIns: includeCheckIns ?? this.includeCheckIns,
    includeDeviceData: includeDeviceData ?? this.includeDeviceData,
    focus: focus == null ? this.focus : focus(),
  );
}

/// Builds a plain-text report that can be shared with a healthcare
/// professional (mirrors the backend `export_report` node).
/// A table in the report: the heading it follows, and its cells.
class ReportTable {
  const ReportTable({
    required this.title,
    required this.header,
    required this.rows,
    this.boldLastRow = true,
    this.fit = false,
    this.calendar = false,
  });

  /// The section heading the table is under (as in the text).
  final String title;
  final List<String> header;
  final List<List<String>> rows;

  /// The last row is a total or average (the readings), drawn in bold.
  final bool boldLastRow;

  /// Few enough columns to fit a phone: the first and last wrap instead of
  /// the table running off the side.
  final bool fit;

  /// Seven days of equal width; days with something noted stand out.
  final bool calendar;
}

class ReportBuilder {
  ReportBuilder({Translate? translate, this._locale})
    : _t = translate ?? defaultTranslate;

  final Translate _t;
  final String? _locale;

  /// The report's locale (dates, numbers).
  String? get locale => _locale;

  /// The readings table of the last [build], as cells, for the PDF: the
  /// text lays it out with spaces. Null without readings.
  ReportTable? readingsTable;

  /// The own trackers of the last [build], as cells; null without any.
  ReportTable? trackersTable;

  /// The tables of the last [build], in the order of the text.
  List<ReportTable> get tables => [
    ?keyNumbersTable,
    ?readingsTable,
    ?trackersTable,
  ];

  /// KEY NUMBERS of the last [build], as cells; null without complaints.
  ReportTable? keyNumbersTable;

  /// The places marked on the body map per complaint in the last
  /// [build], drawn in the PDF under [figuresHeading].
  List<ReportFigure> figures = const [];

  /// The heading the [figures] go under ("WHAT IT WAS LIKE").
  String figuresHeading = '';

  /// The numbered facts of the last [build] an AI summary may use.
  List<String> summaryFacts = const [];

  /// Every complaint and medicine name in the journal, for the checks on
  /// an AI summary.
  Set<String> knownNames = const {};

  List<Chat> selectEntries(List<Chat> chats, ReportOptions options) {
    final from = DateTime(
      options.from.year,
      options.from.month,
      options.from.day,
    );
    final to = Days.add(options.to, 1);
    return chats
        .where(
          (c) =>
              !c.createdAt.isBefore(from) &&
              c.createdAt.isBefore(to) &&
              // A question about the app is not part of the journal.
              ComplaintCounts.isJournalEntry(c) &&
              (options.domains.isEmpty || options.domains.any(c.hasDomain)) &&
              (options.focus?.coversEntry(c) ?? true),
        )
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  /// The heading page 2 starts with; the PDF starts a new page there.
  String get pageTwoHeading => _t('gp.timeline').toUpperCase();

  /// The report for the GP: page 1 is what a GP reads in the first minute
  /// (what to discuss, the key numbers, medicines, readings), page 2 on the
  /// weeks and the entries the patient chose to quote. The patterns the
  /// app noticed are in it as possible links to discuss
  /// ([patternsToDiscuss]), never as conclusions; "what helps" is not.
  String build({
    required List<Chat> chats,
    required List<CheckIn> checkIns,
    required ReportOptions options,
    Map<String, String> fallbackSummaries = const {},
    List<DailyMetrics> metrics = const [],
    String deviceSource = '',
    String name = '',
    DateTime? generatedAt,
    String? summary,
    bool summaryByAi = false,
    Map<String, ({String kind, String words})> alarms = const {},
    List<String> conditions = const [],
    List<MedicineUse> medicines = const [],
    List<String> toDiscuss = const [],
    List<String> patternsToDiscuss = const [],
    Map<String, String> words = const {},
    ({int sessions, int minutes})? exercise,
    List<Reading> readings = const [],
    List<TrackerSummary> trackers = const [],
    DateTime? lastVisit,
    List<String> packLines = const [],
    Set<String> ownWords = const {},
    List<SymptomDetail> details = const [],
  }) {
    final dateFormat = DateFormat('d MMM yyyy', _locale);
    final shortDate = DateFormat('d MMM', _locale);
    final dateTimeFormat = DateFormat('d MMM yyyy, HH:mm', _locale);
    readingsTable = null;
    trackersTable = null;
    keyNumbersTable = null;
    final focus = options.focus;
    final entries = selectEntries(chats, options);
    final from = DateTime(
      options.from.year,
      options.from.month,
      options.from.day,
    );
    final to = Days.add(options.to, 1);
    final totalDays = Days.between(from, to).clamp(1, 100000);
    final loggedDays = {
      for (final e in entries)
        DateTime(e.createdAt.year, e.createdAt.month, e.createdAt.day),
    }.length;
    final periodCheckIns = checkIns
        .where((c) => !c.timestamp.isBefore(from) && c.timestamp.isBefore(to))
        .toList();
    String label(Topic t) => t.label(_t);
    String textOf(Chat c) => words[c.id] ?? '';
    bool isAlarm(Chat c) => alarms[c.id] != null;
    String translate(String k) => _t(k);

    // Header: name, period, how much of it is covered, conditions.
    final b = StringBuffer()
      ..writeln(_t('gp.title').toUpperCase())
      ..writeln('=' * 32);
    if (name.isNotEmpty) b.writeln('${_t('report.doc_name')}: $name');
    if (focus != null) {
      b
        ..writeln(_t('report_focus.doc_name', args: {'name': focus.name}))
        ..writeln(
          _t(
            'report_focus.doc_covers',
            args: {'list': focus.labels.join(', ')},
          ),
        );
    }
    final sinceVisit =
        lastVisit != null &&
        DateTime(lastVisit.year, lastVisit.month, lastVisit.day) == from;
    b.writeln(
      '${_t('report.doc_period')}: ${dateFormat.format(options.from)} – '
      '${dateFormat.format(options.to)}'
      '${sinceVisit ? ' (${_t('gp.since_visit_note')})' : ''}',
    );
    final coverage = _t(
      'gp.coverage',
      args: {'days': '$loggedDays', 'total': '$totalDays'},
    );
    b
      ..writeln(
        conditions.isEmpty
            ? coverage
            : '$coverage – ${_t('gp.conditions_noted', args: {'list': conditions.join(', ')})}',
      )
      ..writeln(
        '${_t('report.doc_generated')}: '
        '${dateTimeFormat.format(generatedAt ?? DateTime.now())}',
      )
      ..writeln();

    // What the patient wants to raise, at the top: a GP reads it first.
    if (toDiscuss.isNotEmpty) {
      b
        ..writeln(_t('prep.report').toUpperCase())
        ..writeln(_t('prep.report_note'));
      for (var i = 0; i < toDiscuss.length; i++) {
        b.writeln('${i + 1}. ${toDiscuss[i]}');
      }
      b.writeln();
    }

    // What the app noticed in the patient's entries, to discuss: possible
    // links with the days behind them, never what they might mean.
    if (patternsToDiscuss.isNotEmpty) {
      b
        ..writeln(_t('spotted.report_heading').toUpperCase())
        ..writeln(_t('spotted.report_note'));
      for (var i = 0; i < patternsToDiscuss.length; i++) {
        b.writeln('${i + 1}. ${patternsToDiscuss[i]}');
      }
      b.writeln();
    }

    // Key numbers from the shared count layer, against the period before.
    final periodDays = totalDays;
    final previous = selectEntries(
      chats,
      options.copyWith(
        from: Days.add(from, -periodDays),
        to: Days.add(from, -1),
      ),
    );
    // A focus report counts only its own complaints.
    bool inFocus(String key) =>
        focus == null || focus.keys.contains(key.split('|').last);
    final keyNumbers = [
      for (final k in GpReport.keyNumbers(
        entries,
        previous: previous,
        label: label,
        textOf: textOf,
        alarmed: isAlarm,
        translate: translate,
      ))
        if (inFocus(k.key)) k,
    ];
    _writeKeyNumbers(b, keyNumbers);
    _writeDetails(b, keyNumbers, details, {for (final e in entries) e.id});
    // The facts an optional AI summary may use, numbered, and every name
    // it must not bring in from elsewhere.
    summaryFacts = [
      _t(
        'gp.fact_period',
        args: {
          'from': dateFormat.format(options.from),
          'to': dateFormat.format(options.to),
          'days': '$loggedDays',
          'total': '$totalDays',
        },
      ),
      for (final k in keyNumbers.take(GpReport.maxKeyNumbers))
        [
          _t(
            k.worst == null ? 'gp.fact_complaint' : 'gp.fact_complaint_rated',
            args: {
              'label': k.label,
              'days': pluralOf(_t, 'levels.count_days', k.days),
              'episodes': '${k.episodes}',
              'worst': '${k.worst}',
            },
          ),
          if (k.previousDays case final p?)
            _t('gp.fact_before', args: {'n': '$p'}),
        ].join(' '),
      for (final u in medicines)
        if (u.medicine.kind == MedicineKind.scheduled)
          _t('gp.fact_regular', args: {'name': u.medicine.label})
        else if (u.days > 0)
          _t(
            'gp.fact_as_needed',
            args: {
              'name': u.medicine.label,
              'days': pluralOf(_t, 'levels.count_days', u.days),
            },
          ),
    ];
    knownNames = {
      for (final k in GpReport.keyNumbers(
        chats,
        label: label,
        textOf: textOf,
        alarmed: isAlarm,
        translate: translate,
      ))
        k.label,
      for (final u in medicines) ...[u.medicine.name, u.medicine.label],
    };

    // One line per active pack (migraine, blood pressure, ...).
    if (packLines.isNotEmpty) {
      b.writeln(_t('gp.packs').toUpperCase());
      for (final p in packLines) {
        b.writeln('- $p');
      }
      b.writeln();
    }

    // Medicines named as taken in the entries but not on the list
    // ("took 2 ibuprofen"): their own line, as the patient wrote them.
    final mentionedDays = <String, Set<DateTime>>{};
    for (final c in entries) {
      for (final name in EntryCorrections.medicinesOf(
        c.id,
        MedicineMentions.takenIn(textOf(c)),
      )) {
        if (medicines.any(
          (u) =>
              MedicineMentions.same(u.medicine.name, name) ||
              MedicineMentions.same(u.medicine.label, name),
        )) {
          continue;
        }
        final key = mentionedDays.keys
            .where((k) => MedicineMentions.same(k, name))
            .firstOrNull;
        (mentionedDays[key ?? name] ??= {}).add(
          DateTime(c.createdAt.year, c.createdAt.month, c.createdAt.day),
        );
      }
    }
    final mentioned = mentionedDays.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    knownNames = {...knownNames, for (final m in mentioned) m.key};
    _writeMedicines(
      b,
      medicines,
      options,
      dateFormat,
      mentioned: [
        for (final m in mentioned) (name: m.key, days: m.value.length),
      ],
    );
    final periodReadings = [
      for (final r in readings)
        if (r.at != null && !r.at!.isBefore(from) && r.at!.isBefore(to)) r,
    ];
    _writeReadingsShort(b, periodReadings, conditions);

    if (summary != null && summary.trim().isNotEmpty) {
      b
        ..writeln(_t('report.doc_summary').toUpperCase())
        ..writeln(summary.trim());
      if (summaryByAi) b.writeln('(${_t('gp.summary_drafted')})');
      b.writeln();
    }
    // Entries where urgent help was advised and the user kept in.
    final alarmed = [
      for (final e in entries)
        if (alarms[e.id] != null) e,
    ];
    if (alarmed.isNotEmpty) {
      b.writeln(_t('report.doc_alarms').toUpperCase());
      for (final e in alarmed) {
        final a = alarms[e.id]!;
        final said = a.words.replaceAll('\n', ' ').trim();
        b.writeln(
          '- ${dateTimeFormat.format(e.createdAt)}: '
          '${_t('report.alarm_${a.kind}')}: '
          '"${said.length > 160 ? '${said.substring(0, 159)}…' : said}"',
        );
      }
      b
        ..writeln(_t('report.doc_alarms_note'))
        ..writeln();
    }

    // Page 2: the weeks, one line each.
    b
      ..writeln(pageTwoHeading)
      ..writeln(_t('gp.timeline_note'));
    for (final w in GpReport.weeks(
      entries,
      from: from,
      to: options.to,
      label: label,
      textOf: textOf,
      alarmed: isAlarm,
      translate: translate,
    )) {
      final shown = [
        for (final i in w.items)
          if (inFocus(i.key)) i,
      ];
      final items = shown.isEmpty
          ? _t(w.logged == 0 ? 'gp.week_none' : 'gp.week_nothing')
          : [
              for (final i in shown)
                '${i.label} ${pluralOf(_t, 'levels.count_days', i.days)}'
                    '${i.worst == null ? '' : ' (${_t('gp.worst', args: {'n': '${i.worst}'})})'}',
            ].join('; ');
      b.writeln(
        '- ${_t('gp.week', args: {'date': shortDate.format(w.monday), 'items': items})}',
      );
    }

    final overview = <String>[
      if (focus != null) _t('report_focus.doc_left_out'),
      if (exercise != null && exercise.sessions > 0)
        _t(
          'report.doc_exercise${exercise.minutes == 0 ? '_untimed' : ''}${exercise.sessions == 1 ? '_one' : ''}',
          args: {
            'sessions': '${exercise.sessions}',
            'minutes': '${exercise.minutes}',
          },
        ),
      if (options.includeCheckIns && periodCheckIns.isNotEmpty)
        _t(
          'report.doc_checkins',
          args: {
            'count': '${periodCheckIns.length}',
            'mood': _avg(periodCheckIns.map((c) => c.mood)),
            'energy': _avg(periodCheckIns.map((c) => c.energy)),
          },
        ),
    ];
    if (overview.isNotEmpty) {
      b
        ..writeln()
        ..writeln(_t('report.doc_overview').toUpperCase());
      for (final o in overview) {
        b.writeln('- $o');
      }
    }
    if (options.includeDeviceData) {
      _writeDeviceData(b, metrics, options, deviceSource, dateFormat);
    }
    _writeReadings(b, periodReadings, conditions);
    _writeTrackers(b, trackers);

    // The entries the patient chose to quote, in their own words.
    final quoted = [
      for (final e in entries)
        if (ownWords.contains(e.id) && textOf(e).trim().isNotEmpty) e,
    ];
    if (quoted.isNotEmpty) {
      b
        ..writeln()
        ..writeln(_t('gp.own_words').toUpperCase())
        ..writeln(_t('gp.own_words_note'));
      for (final e in quoted) {
        final said = textOf(e)
            .split(RegExp('[\n${ComplaintTimeline.messageBreak}]'))
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty);
        b.writeln(
          '- ${dateTimeFormat.format(e.createdAt)}: "${said.join(' / ')}"',
        );
      }
    }

    b
      ..writeln()
      ..writeln('—')
      ..writeln(_t('gp.footer'))
      ..writeln(coverage);
    return b.toString();
  }

  String _avg(Iterable<int?> v) {
    final a = Levels.average(v);
    return a == null ? '–' : LocalFormat.decimal(a, locale: _locale);
  }

  /// KEY NUMBERS: per complaint the days, episodes, worst rating and the
  /// days in the period before, as a table.
  /// WHAT IT WAS LIKE: per complaint, what the patient told when the app
  /// asked ("usually front of the head, throbbing") and what they were
  /// doing when it started. No counts. Nothing when nothing was told.
  void _writeDetails(
    StringBuffer b,
    List<KeyNumber> rows,
    List<SymptomDetail> details,
    Set<String> entryIds,
  ) {
    figures = const [];
    figuresHeading = '';
    if (details.isEmpty) return;
    final texts = SymptomDetails.reportTexts(details, entryIds, _t);
    final lines = <String>[];
    final written = <String>{};
    final drawn = <ReportFigure>[];
    for (final k in rows) {
      final key = k.key.split('|').last;
      final text = texts[key];
      if (text == null || !written.add(key)) continue;
      lines.add('- ${k.label}: $text');
      final marks = <BodyMark>[
        for (final d in details)
          if (d.key == key && entryIds.contains(d.chatId)) ...d.marks,
      ];
      final unique = <BodyMark>[];
      for (final m in marks) {
        if (!unique.contains(m)) unique.add(m);
      }
      if (unique.isNotEmpty) drawn.add(ReportFigure(k.label, unique));
    }
    if (lines.isEmpty) return;
    figures = drawn;
    figuresHeading = _t('detail.report_title').toUpperCase();
    b
      ..writeln(figuresHeading)
      ..writeln(_t('detail.report_note'));
    lines.forEach(b.writeln);
    b.writeln();
  }

  void _writeKeyNumbers(StringBuffer b, List<KeyNumber> rows) {
    final title = _t('gp.key_numbers').toUpperCase();
    b.writeln(title);
    if (rows.isEmpty) {
      b
        ..writeln('- ${_t('gp.key_none')}')
        ..writeln();
      return;
    }
    String vs(KeyNumber k) {
      final p = k.previousDays;
      if (p == null) return '–';
      if (p == 0) return _t('gp.vs_new');
      if (p == k.days) return _t('gp.vs_same');
      return _t(k.days > p ? 'gp.vs_up' : 'gp.vs_down', args: {'n': '$p'});
    }

    final header = [
      _t('gp.col_complaint'),
      _t('gp.col_days'),
      _t('gp.col_episodes'),
      _t('gp.col_worst'),
      _t('gp.col_vs'),
    ];
    final shown = rows.take(GpReport.maxKeyNumbers).toList();
    final cells = [
      for (final k in shown)
        [
          k.label,
          '${k.days}',
          '${k.episodes}',
          k.worst == null ? '–' : '${k.worst}/10',
          vs(k),
        ],
    ];
    keyNumbersTable = ReportTable(
      fit: true,
      title: title,
      header: header,
      rows: cells,
      boldLastRow: false,
    );
    final widths = [
      for (var c = 0; c < header.length; c++)
        [header, ...cells].fold(0, (w, r) => r[c].length > w ? r[c].length : w),
    ];
    String row(List<String> r) => [
      for (var c = 0; c < r.length; c++) r[c].padRight(widths[c]),
    ].join('  ').trimRight();
    b
      ..writeln(_t('gp.key_note'))
      ..writeln(row(header));
    for (final r in cells) {
      b.writeln(row(r));
    }
    if (rows.length > shown.length) {
      b.writeln(
        '- ${_t('gp.key_more', args: {'n': '${rows.length - shown.length}'})}',
      );
    }
    b.writeln();
  }

  /// MEDICINES: the regular ones, then the as-needed ones with the days
  /// they were taken, as the patient marked them.
  void _writeMedicines(
    StringBuffer b,
    List<MedicineUse> medicines,
    ReportOptions options,
    DateFormat dateFormat, {
    List<({String name, int days})> mentioned = const [],
  }) {
    var leftOut = 0;
    if (options.focus case final focus?) {
      final split = focus.medicines(medicines);
      medicines = split.kept;
      leftOut = split.leftOut;
    }
    String stopped(Medicine m) => m.stopped == null
        ? ''
        : '; ${_t('medicines.stopped_on', args: {'date': dateFormat.format(m.stopped!)})}';
    String name(Medicine m) =>
        '${m.label}${m.reason.isEmpty ? '' : ' (${m.reason})'}';
    final regular = [
      for (final u in medicines)
        if (u.medicine.kind == MedicineKind.scheduled)
          '${name(u.medicine)}: '
              '${_t('medicines.report_every_day', args: {'times': u.medicine.times.join(', ')})}'
              '${u.planned > 0 ? ', ${_t('medicines.report_taken', args: {'taken': '${u.takenPlanned}', 'planned': '${u.planned}', 'date': dateFormat.format(u.countedFrom ?? options.from)})}' : ''}'
              '${stopped(u.medicine)}',
    ];
    final asNeeded = [
      for (final u in medicines)
        if (u.medicine.kind != MedicineKind.scheduled)
          '${name(u.medicine)}: '
              '${u.days > 0 ? _t('gp.on_days', args: {'days': pluralOf(_t, 'levels.count_days', u.days)}) : _t('gp.not_taken')}'
              '${stopped(u.medicine)}',
    ];
    b
      ..writeln(_t('gp.medicines').toUpperCase())
      ..writeln(
        '- ${_t('gp.regular')}: ${regular.isEmpty ? _t('gp.none') : regular.join('; ')}',
      )
      ..writeln(
        '- ${_t('gp.as_needed')}: ${asNeeded.isEmpty ? _t('gp.none') : asNeeded.join('; ')}',
      );
    if (mentioned.isNotEmpty) {
      b.writeln(
        '- ${_t('gp.mentioned')}: ${[for (final m in mentioned) '${m.name} (${pluralOf(_t, 'levels.count_days', m.days)})'].join(', ')}',
      );
    }
    if (leftOut > 0) {
      b.writeln(
        '- ${_t('report_focus.doc_medicines_left_out', args: {'n': '$leftOut'})}',
      );
    }
    b.writeln();
  }

  /// READINGS on page 1: per kind how many and the plain average,
  /// self-measured; the table is on page 2.
  void _writeReadingsShort(
    StringBuffer b,
    List<Reading> readings,
    List<String> conditions,
  ) {
    b.writeln(_t('gp.readings').toUpperCase());
    if (readings.isEmpty) {
      b
        ..writeln('- ${_t('gp.readings_none')}')
        ..writeln();
      return;
    }
    final language = _locale ?? 'en';
    String value(Reading r) => Readings.number(r, languageCode: language);
    final diabetes = Readings.glucoseCondition(conditions);
    for (final s in ReadingSummary.of(readings)) {
      final kind = _t('readings.kind_${s.kind.name}');
      final count = s.count == 1
          ? _t('readings.count_one')
          : _t('readings.count_other', args: {'count': '${s.count}'});
      b.writeln(
        '- ${_t(
          'readings.report_kind',
          args: {
            'kind': s.kind == ReadingKind.glucose && diabetes != null ? _t('readings.part_of', args: {'kind': kind, 'condition': diabetes}) : kind,
            'unit': _t('readings.unit_${s.kind.name}'),
            'count': count,
            'average': _t('readings.average', args: {'value': value(s.average)}),
          },
        )}',
      );
    }
    b
      ..writeln('- ${_t('gp.self_measured')}')
      ..writeln();
  }

  /// Period averages of imported device data (steps, sleep, heart rate,
  /// weight, blood pressure). Skipped when nothing was imported.
  void _writeDeviceData(
    StringBuffer b,
    List<DailyMetrics> metrics,
    ReportOptions options,
    String source,
    DateFormat dateFormat,
  ) {
    final from = CheckIn.dayKey(options.from);
    final to = CheckIn.dayKey(options.to);
    final days = metrics
        .where(
          (m) =>
              m.day.compareTo(from) >= 0 &&
              m.day.compareTo(to) <= 0 &&
              !m.isEmpty,
        )
        .toList();
    if (days.isEmpty) return;

    String? avg(Iterable<num?> values, String Function(double) format) {
      final v = values.whereType<num>().toList();
      if (v.isEmpty) return null;
      final mean = v.fold<num>(0, (a, b) => a + b) / v.length;
      return '${format(mean)} (${pluralOf(_t, 'report.doc_device_days', v.length)})';
    }

    String duration(double minutes) {
      final m = minutes.round();
      return _t(
        'health.hours_minutes',
        args: {'h': '${m ~/ 60}', 'm': (m % 60).toString().padLeft(2, '0')},
      );
    }

    final lines = <String>[
      ?_line(
        'report.doc_device_sleep',
        avg(days.map((d) => d.sleepMinutes), duration),
      ),
      ?_line(
        'report.doc_device_steps',
        avg(
          days.map((d) => d.steps),
          (v) => LocalFormat.whole(v, locale: _locale),
        ),
      ),
      ?_line(
        'report.doc_device_active',
        avg(days.map((d) => d.activeMinutes), (v) => '${v.round()} min'),
      ),
      ?_line(
        'report.doc_device_rhr',
        avg(days.map((d) => d.restingHeartRate), (v) => '${v.round()} bpm'),
      ),
      ?_line(
        'report.doc_device_hrv',
        avg(days.map((d) => d.hrvMs), (v) => '${v.round()} ms'),
      ),
      ?_line(
        'report.doc_device_oxygen',
        avg(days.map((d) => d.bloodOxygen), (v) => '${v.toStringAsFixed(0)}%'),
      ),
    ];
    final bp = days.where((d) => d.systolic != null).toList();
    if (bp.isNotEmpty) {
      double mean(Iterable<double> xs) =>
          xs.fold<double>(0, (a, b) => a + b) / xs.length;
      final dia = bp.map((d) => d.diastolic).whereType<double>();
      lines.add(
        '${_t('report.doc_device_bp')}: '
        '${mean(bp.map((d) => d.systolic!)).round()}/'
        '${dia.isEmpty ? '?' : mean(dia).round()} mmHg '
        '(${pluralOf(_t, 'report.doc_device_days', bp.length)})',
      );
    }
    final weights = days.where((d) => d.weightKg != null).toList();
    String kg(num v) =>
        '${LocalFormat.decimal(v, digits: v % 1 == 0 ? 0 : 1, locale: _locale)} kg';
    if (weights.isNotEmpty) {
      final first = weights.first, last = weights.last;
      lines.add(
        '${_t('report.doc_device_weight')}: '
        '${weights.length > 1 && first.day != last.day ? '${kg(first.weightKg!)} (${dateFormat.format(first.date)}) → ' : ''}'
        '${kg(last.weightKg!)} (${dateFormat.format(last.date)})',
      );
    }
    final workouts = days.fold(0, (n, d) => n + d.workoutList.length);
    if (workouts > 0) {
      lines.add(_t('report.doc_device_workouts', args: {'count': '$workouts'}));
    }
    if (lines.isEmpty) return;

    b
      ..writeln()
      ..writeln(
        _t('report.doc_device_header', args: {'source': source}).toUpperCase(),
      );
    for (final line in lines) {
      b.writeln('- $line');
    }
  }

  /// The readings written in the journal (blood pressure, pulse, glucose,
  /// temperature) as a table with date and time, then per kind how many
  /// and the average. No reference values: that is for the doctor.
  void _writeReadings(
    StringBuffer b,
    List<Reading> readings,
    List<String> conditions,
  ) {
    if (readings.isEmpty) return;
    final language = _locale ?? 'en';
    final when = DateFormat('d MMM yyyy, HH:mm', _locale);
    final summaries = ReadingSummary.of(readings);
    final kinds = [for (final s in summaries) s.kind];
    String value(Reading r) => Readings.number(r, languageCode: language);
    String kindName(ReadingKind k) => _t('readings.kind_${k.name}');
    String unit(ReadingKind k) => _t('readings.unit_${k.name}');
    final diabetes = Readings.glucoseCondition(conditions);
    String label(ReadingKind k) => k == ReadingKind.glucose && diabetes != null
        ? _t(
            'readings.part_of',
            args: {'kind': kindName(k), 'condition': diabetes},
          )
        : kindName(k);

    // One row per entry (and per extra reading of a kind in it).
    final rows = <List<String>>[];
    final byEntry = <String, List<Reading>>{};
    for (final r in readings) {
      (byEntry['${r.entryId}|${r.at}'] ??= []).add(r);
    }
    for (final group in byEntry.values) {
      final perKind = {
        for (final k in kinds)
          k: [
            for (final r in group)
              if (r.kind == k) r,
          ],
      };
      final lines = perKind.values.fold(
        0,
        (n, l) => l.length > n ? l.length : n,
      );
      for (var i = 0; i < lines; i++) {
        rows.add([
          i == 0 ? when.format(group.first.at!) : '',
          for (final k in kinds)
            i < perKind[k]!.length ? value(perKind[k]![i]) : '',
        ]);
      }
    }
    rows.add([
      _t('readings.report_average'),
      for (final s in summaries) value(s.average),
    ]);
    final header = [
      _t('readings.report_when'),
      for (final k in kinds) '${kindName(k)} (${unit(k)})',
    ];
    final widths = [
      for (var c = 0; c < header.length; c++)
        [header, ...rows].fold(0, (w, r) => r[c].length > w ? r[c].length : w),
    ];
    String row(List<String> cells) => [
      for (var c = 0; c < cells.length; c++) cells[c].padRight(widths[c]),
    ].join('  ').trimRight();
    readingsTable = ReportTable(
      title: _t('readings.report_title').toUpperCase(),
      header: header,
      rows: rows,
    );

    b
      ..writeln()
      ..writeln(_t('readings.report_title').toUpperCase())
      ..writeln(_t('readings.report_note'))
      ..writeln(row(header));
    for (final r in rows) {
      b.writeln(row(r));
    }
    for (final s in summaries) {
      final count = s.count == 1
          ? _t('readings.count_one')
          : _t('readings.count_other', args: {'count': '${s.count}'});
      final average = _t('readings.average', args: {'value': value(s.average)});
      b.writeln(
        '- ${_t('readings.report_kind', args: {
          'kind': label(s.kind),
          'unit': unit(s.kind),
          'count': count,
          'average': s.kind == ReadingKind.temperature ? '$average, ${_t('readings.highest', args: {'value': value(s.highest)})}' : average,
        })}',
      );
    }
  }

  /// The user's own trackers as a small table: what each showed in the
  /// period ("yes on 6 of 30 days", "average 5.8/10"). Only trackers with
  /// something noted in the period.
  void _writeTrackers(StringBuffer b, List<TrackerSummary> trackers) {
    final shown = [
      for (final s in trackers)
        if (!s.isEmpty) s,
    ];
    if (shown.isEmpty) return;
    String name(TrackerSummary s) => s.tracker.unit.isEmpty
        ? s.tracker.name
        : '${s.tracker.name} (${s.tracker.unit})';
    final header = [
      _t('trackers.report_tracker'),
      _t('trackers.report_period'),
    ];
    final rows = [
      for (final s in shown) [name(s), s.describe(_t, locale: _locale)],
    ];
    final title = _t('trackers.report_title').toUpperCase();
    trackersTable = ReportTable(
      title: title,
      header: header,
      rows: rows,
      boldLastRow: false,
    );
    final width = [
      header,
      ...rows,
    ].fold(0, (w, r) => r[0].length > w ? r[0].length : w);
    b
      ..writeln()
      ..writeln(title)
      ..writeln(_t('trackers.report_note'));
    for (final r in [header, ...rows]) {
      b.writeln('${r[0].padRight(width)}  ${r[1]}'.trimRight());
    }
  }

  String? _line(String key, String? value) =>
      value == null ? null : '${_t(key)}: $value';
}

/// The places marked on the body map for one complaint, for a drawing in
/// the PDF.
class ReportFigure {
  const ReportFigure(this.label, this.marks);

  /// The complaint: "Knee pain".
  final String label;
  final List<BodyMark> marks;
}
