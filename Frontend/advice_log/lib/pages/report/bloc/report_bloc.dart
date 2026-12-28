import 'package:clock/clock.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/services/access.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/conditions.dart';
import 'package:advice_log/services/alarm_review.dart';
import 'package:advice_log/services/gp_report.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/visits.dart';
import 'package:advice_log/services/packs/packs.dart';
import 'package:advice_log/services/packs/migraine.dart';
import 'package:advice_log/services/packs/period.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/translator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/services/report_focus.dart';
import 'package:advice_log/services/tracker_stats.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

part 'report_event.dart';
part 'report_state.dart';

class ReportBloc extends Bloc<ReportEvent, ReportState> {
  final ChatRepository _chatRepository;
  final CheckInRepository _checkInRepository;
  final SettingsRepository _settingsRepository;
  final HealthRepository? _healthRepository;

  late ReportBuilder _builder;
  late PeriodSummary _summary;
  late ReportOptions _options;

  /// AI-written summary and the selection it was written for.
  String? _aiSummary;
  String? _aiSummaryFor;

  /// The preset for "since the last visit" (up to a year): the default.
  static const int sinceVisit = -2;
  int? _presetDays = sinceVisit;

  /// What the user chose in the review: left out, quoted.
  ReportChoices _choices = const ReportChoices();

  /// A checked AI draft the user has not accepted yet, and its selection.
  String? _aiDraft;
  String? _aiDraftFor;

  ReportBloc(
    this._chatRepository,
    this._checkInRepository,
    this._settingsRepository, {
    HealthRepository? health,
  }) : _healthRepository = health,
       super(ReportLoadingState()) {
    on<InitReportEvent>((event, emit) async {
      _builder = ReportBuilder(locale: event.locale);
      _summary = PeriodSummary(locale: event.locale);
      _choices = ReportChoices.load();
      _options = ReportOptions(from: clock.now(), to: clock.now());
      emit(await _build());
    });
    on<SetReportRemovedEvent>((event, emit) async {
      _choices = _choices.remove(event.chatId, event.removed);
      await _saveChoices();
      emit(await _build());
    });
    on<SetReportAlarmRemovedEvent>((event, emit) async {
      _choices = _choices.removeAlarm(event.chatId, event.removed);
      await _saveChoices();
      emit(await _build());
    });
    on<SetReportOwnWordsEvent>((event, emit) async {
      _choices = _choices.quote(event.chatId, event.on);
      await _saveChoices();
      emit(await _build());
    });
    on<UseAiDraftEvent>((event, emit) async {
      final current = state;
      final text = event.text.trim();
      if (current is! ReportReadyState || text.isEmpty) return;
      _aiSummary = text;
      _aiSummaryFor = current.selectionKey;
      _aiDraft = null;
      emit(await _build());
    });
    on<SetReportPeriodEvent>((event, emit) async {
      _presetDays = event.days;
      _options = _options.copyWith(
        from: _startFor(event.days),
        to: clock.now(),
      );
      emit(await _build());
    });
    on<SetReportRangeEvent>((event, emit) async {
      _presetDays = -1;
      _options = _options.copyWith(from: event.from, to: event.to);
      emit(await _build());
    });
    on<SetReportFocusEvent>((event, emit) async {
      // A focus replaces the category filter: one or the other.
      _options = _options.copyWith(focus: () => event.focus, domains: {});
      emit(await _build());
    });
    on<SaveReportFocusEvent>((event, emit) async {
      await ReportFocuses.save(event.focus);
      _options = _options.copyWith(focus: () => event.focus, domains: {});
      emit(await _build());
    });
    on<DeleteReportFocusEvent>((event, emit) async {
      await ReportFocuses.delete(event.id);
      if (_options.focus?.id == event.id) {
        _options = _options.copyWith(focus: () => null);
      }
      emit(await _build());
    });
    on<ToggleReportDomainEvent>((event, emit) async {
      final domains = {..._options.domains};
      if (!domains.remove(event.domain)) domains.add(event.domain);
      _options = _options.copyWith(domains: domains);
      emit(await _build());
    });
    on<WriteAiSummaryEvent>((event, emit) async {
      final current = state;
      if (current is! ReportReadyState) return;
      emit(await _build(isWritingSummary: true));
      // Numbered facts in, a draft out; every sentence is checked against
      // the facts it cites, and the user edits what is left.
      final draft = await writeSummaryDraft(
        _chatRepository.summarizePeriod,
        SummaryVerifier(
          facts: _builder.summaryFacts,
          knownNames: _builder.knownNames,
          languageCode: event.languageCode,
        ),
        languageCode: event.languageCode,
      );
      if (draft != null) {
        _aiDraft = draft;
        _aiDraftFor = current.selectionKey;
      }
      emit(await _build(summaryFailed: draft == null));
    });
    on<UseLocalSummaryEvent>((event, emit) async {
      _aiSummary = null;
      _aiDraft = null;
      emit(await _build());
    });
    on<ToggleReportDeviceDataEvent>((event, emit) async {
      _options = _options.copyWith(
        includeDeviceData: !_options.includeDeviceData,
      );
      emit(await _build());
    });
    on<RefreshReportEvent>((event, emit) async => emit(await _build()));
    on<ToggleReportCheckInsEvent>((event, emit) async {
      _options = _options.copyWith(includeCheckIns: !_options.includeCheckIns);
      emit(await _build());
    });
    on<GenerateReportSummariesEvent>((event, emit) async {
      final current = state;
      if (current is! ReportReadyState) return;
      emit(await _build(isGenerating: true));
      for (final entry in current.entries.where((e) => e.summary == null)) {
        await _chatRepository.summarize(
          entry.id,
          languageCode: event.languageCode,
        );
      }
      emit(await _build());
    });
  }

  /// One line per pack the user follows, counted for the report's
  /// period the way the pack itself counts.
  List<String> _packLines(
    List<Chat> chats,
    List<Reading> readings,
    ReportOptions options,
  ) {
    Set<PackId> packs;
    try {
      packs = Packs.chosen();
    } catch (_) {
      return const [];
    }
    String t(String k, {Map<String, String>? args}) => k.tr(namedArgs: args);
    String days(int n) => pluralOf(t, 'levels.count_days', n);
    final medicines = getIt.isRegistered<MedicineRepository>()
        ? getIt<MedicineRepository>()
        : null;
    final from = Days.start(options.from);
    final to = Days.add(Days.start(options.to), 1);
    final inPeriod = [
      for (final c in chats)
        if (!c.createdAt.isBefore(from) && c.createdAt.isBefore(to)) c,
    ];
    return [
      if (packs.contains(PackId.migraine))
        () {
          final s = HeadacheStats.of(
            entries: chats,
            textOf: _chatRepository.userWords,
            from: options.from,
            to: options.to,
            doses: medicines?.doses() ?? const [],
            medicines: medicines?.all() ?? const [],
          );
          return 'gp.pack_migraine'.tr(
            namedArgs: {
              'headache': days(s.headacheDays.length),
              'migraine': days(s.migraineDays.length),
              'attacks': pluralOf(t, 'gp.attacks', s.attacks.length),
              'acute': days(s.anyAcuteDays.length),
            },
          );
        }(),
      if (packs.contains(PackId.bloodPressure))
        () {
          final bp = [
            for (final r in readings)
              if (r.kind == ReadingKind.bloodPressure &&
                  r.at != null &&
                  !r.at!.isBefore(from) &&
                  r.at!.isBefore(to))
                r,
          ];
          return 'gp.pack_bp'.tr(
            namedArgs: {
              'count': '${bp.length}',
              'days': days({for (final r in bp) Days.start(r.at!)}.length),
            },
          );
        }(),
      if (packs.contains(PackId.period))
        () {
          final p = PeriodDays.of(inPeriod, textOf: _chatRepository.userWords);
          return 'gp.pack_period'.tr(
            namedArgs: {
              'starts': pluralOf(t, 'gp.periods', p.starts.length),
              'days': days(p.days.length),
            },
          );
        }(),
    ];
  }

  DateTime? _lastVisit() {
    try {
      return Visits.lastVisit;
    } catch (_) {
      // No database (tests of the report alone).
      return null;
    }
  }

  Future<void> _saveChoices() async {
    try {
      await _choices.save();
    } catch (_) {
      // No database: the choices hold for this report only.
    }
  }

  /// What the user checks before sharing: entries the app was unsure
  /// about, urgent advice not looked at yet, and every entry that can be
  /// quoted in their own words (off unless they turn it on).
  List<ReviewItem> _reviewItems(
    List<Chat> entries,
    List<Chat> left,
    Map<String, ({String kind, String words})> alarms,
  ) {
    final unsure = <ReviewItem>[];
    final alarmItems = <ReviewItem>[];
    final words = <ReviewItem>[];
    // Entries left out stay on the list, so they can be put back.
    for (final c in [
      ...entries,
      ...left,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt))) {
      if (ReportReview.isUnsure(c, Database.getMessagesForChat(c.id))) {
        unsure.add(
          ReviewItem(
            kind: ReviewKind.unsure,
            chatId: c.id,
            at: c.createdAt,
            text: c.title,
          ),
        );
      }
      final alarm =
          alarms[c.id] ??
          (_choices.alarmsRemoved.contains(c.id)
              ? _chatRepository.alarmOf(c)
              : null);
      final review = AlarmReview.of(c.id);
      if (alarm != null &&
          (review == null || review.status == AlarmStatus.asked)) {
        alarmItems.add(
          ReviewItem(
            kind: ReviewKind.alarm,
            chatId: c.id,
            at: c.createdAt,
            text: alarm.words,
          ),
        );
      }
      final said = _chatRepository.userWords(c).trim();
      if (said.isNotEmpty && !_choices.removed.contains(c.id)) {
        words.add(
          ReviewItem(
            kind: ReviewKind.ownWords,
            chatId: c.id,
            at: c.createdAt,
            text: said.replaceAll(ComplaintTimeline.messageBreak, ' / '),
          ),
        );
      }
    }
    return [...alarmItems, ...unsure, ...words];
  }

  Future<List<String>> _patternLines(Set<String>? complaints) async {
    try {
      final spotted = await SpottedLinks.current(
        translate: (key, {args}) => key.tr(namedArgs: args),
      );
      return ReportPatterns.lines(
        spotted,
        translate: (key, {args}) => key.tr(namedArgs: args),
        complaints: complaints,
      );
    } catch (e) {
      debugPrint('Report without patterns: $e');
      return const [];
    }
  }

  DateTime _startFor(int? days) {
    // "All" is narrowed to the first entry in _build.
    if (days == null) return DateTime(2000);
    return clock.now().subtract(Duration(days: days - 1));
  }

  Future<ReportReadyState> _build({
    bool isGenerating = false,
    bool isWritingSummary = false,
    bool summaryFailed = false,
  }) async {
    final allChats = await _chatRepository.getAllChats();
    // What the user left out in the review: only out of the report.
    final chats = [
      for (final c in allChats)
        if (!_choices.removed.contains(c.id)) c,
    ];
    var options = _options;
    if (_presetDays == sinceVisit) {
      options = options.copyWith(
        from: GpReport.defaultFrom(
          now: clock.now(),
          lastVisit: _lastVisit(),
          firstEntry: allChats.isEmpty
              ? null
              : allChats
                    .map((c) => c.createdAt)
                    .reduce((a, b) => a.isBefore(b) ? a : b),
        ),
        to: clock.now(),
      );
    }
    // A report narrowed to some complaints needs a plan or the trial; the
    // GP report of everything written never does.
    final canFocus = Access.has;
    if (!canFocus) options = options.copyWith(focus: () => null);
    final focus = options.focus;
    if (_presetDays == null && chats.isNotEmpty) {
      // "All": start at the first entry for a readable period line.
      final first = chats
          .map((c) => c.createdAt)
          .reduce((a, b) => a.isBefore(b) ? a : b);
      options = options.copyWith(from: first);
    }
    final profile = _settingsRepository.getProfile();
    final health = _healthRepository;
    final metrics = health != null && health.isConnected
        ? health.days(from: options.from, to: options.to)
        : const <DailyMetrics>[];
    final entries = _builder.selectEntries(chats, options);
    final fallback = _chatRepository.fallbackSummaries();
    final from = DateTime(
      options.from.year,
      options.from.month,
      options.from.day,
    );
    final to = Days.add(options.to, 1);
    final facts = PeriodFacts(
      from: options.from,
      to: options.to,
      entries: entries,
      texts: {for (final c in entries) c.id: c.summary ?? fallback[c.id] ?? ''},
      followUps: _chatRepository.followUpOutcomes(entries),
      allFollowUps: _chatRepository.allFollowUpOutcomes(entries),
      words: {for (final c in entries) c.id: _chatRepository.userWords(c)},
      alarmIds: {
        for (final c in entries)
          if (_chatRepository.isAlarm(c)) c.id,
      },
      checkIns: options.includeCheckIns
          ? [
              for (final c in _checkInRepository.getAll())
                if (!c.timestamp.isBefore(from) && c.timestamp.isBefore(to)) c,
            ]
          : const <CheckIn>[],
      metrics: options.includeDeviceData ? metrics : const [],
      // No patterns in the report for the GP: counts, not links.
      patterns: const [],
    );
    final selectionKey = [
      options.from.toIso8601String(),
      options.to.toIso8601String(),
      options.domains.map((d) => d.id).join(','),
      options.includeCheckIns,
      options.includeDeviceData,
      focus?.keys.join(',') ?? '',
      entries.length,
    ].join('|');
    // A different selection needs a new AI summary.
    if (_aiSummaryFor != selectionKey) _aiSummary = null;
    if (_aiDraftFor != selectionKey) _aiDraft = null;
    // Urgent advice the user left out of the report in the review.
    // This period and the one before it (KEY NUMBERS compares them).
    final windowStart = Days.add(from, -Days.between(from, to));
    final window = [
      for (final c in chats)
        if (!c.createdAt.isBefore(windowStart) && c.createdAt.isBefore(to)) c,
    ];
    final alarms = {
      for (final c in window)
        if (!_choices.alarmsRemoved.contains(c.id))
          if (_chatRepository.alarmOf(c) case final a?) c.id: a,
    };
    final summary = _aiSummary ?? _summary.local(facts);
    final medicines = getIt.isRegistered<MedicineRepository>()
        ? getIt<MedicineRepository>().use(options.from, options.to)
        : const <MedicineUse>[];
    final readings = _chatRepository.readingsIn(entries);
    var toDiscuss = switch (AppointmentPreps.load()) {
      // The most important points, as on the list before "Show all".
      final p? when p.inReport => AppointmentPreps.shown(p.points),
      _ => const <PrepPoint>[],
    };
    if (focus != null) {
      toDiscuss = focus.points(
        toDiscuss,
        medicines: [
          for (final u in focus.medicines(medicines).kept) u.medicine,
        ],
        hasReadings: readings.isNotEmpty,
      );
    }
    final trackers = getIt.isRegistered<TrackerRepository>()
        ? getIt<TrackerRepository>()
        : null;
    // The patterns the app noticed, unless the user left them out: on a
    // focus report only those about its complaints.
    final patternsToDiscuss = await _patternLines(focus?.keys.toSet());

    return ReportReadyState(
      options: options,
      presetDays: _presetDays,
      entries: entries,
      availableDomains: {for (final c in chats) ...c.domains}.toList()
        ..sort((a, b) => a.index.compareTo(b.index)),
      text: _builder.build(
        chats: chats,
        checkIns: _checkInRepository.getAll(),
        options: options,
        fallbackSummaries: _chatRepository.fallbackSummaries(),
        metrics: metrics,
        deviceSource: health?.platformName ?? '',
        name: profile.name,
        summary: summary,
        summaryByAi: _aiSummary != null,
        medicines: medicines,
        conditions: Conditions.all,
        toDiscuss: [for (final x in toDiscuss) x.text],
        patternsToDiscuss: patternsToDiscuss,
        lastVisit: _lastVisit(),
        packLines: [
          ..._packLines(window, readings, options),
          ...PackLines.of(
            options.from,
            options.to,
            (k, {args}) => k.tr(namedArgs: args),
          ),
        ],
        ownWords: _choices.ownWords,
        details: SymptomDetails.allAnswers(),
        exercise: () {
          // Health app workouts and sessions logged by hand in the period.
          final sessions = [
            for (final s in getIt<ExerciseRepository>().allSessions())
              if (!s.at.isBefore(options.from) && !s.at.isAfter(options.to)) s,
          ];
          return (
            sessions: sessions.length,
            minutes: sessions.fold(0, (a, s) => a + s.minutes),
          );
        }(),
        words: {for (final c in window) c.id: _chatRepository.userWords(c)},
        readings: readings,
        trackers: [
          for (final t in trackers?.all() ?? const [])
            ?TrackerSummary.of(
              t,
              trackers!.valuesIn(t.id, options.from, options.to),
              from: options.from,
              to: options.to,
              today: clock.now(),
            ),
        ],
        alarms: alarms,
      ),
      review: _reviewItems(entries, [
        for (final c in _builder.selectEntries(allChats, options))
          if (_choices.removed.contains(c.id)) c,
      ], alarms),
      choices: _choices,
      aiDraft: _aiDraft,
      lastVisit: _lastVisit(),
      pageTwoHeading: _builder.pageTwoHeading,
      // After text: arguments run in order, and build sets it.
      readingsTable: _builder.readingsTable,
      tables: _builder.tables,
      figures: _builder.figures,
      figuresHeading: _builder.figuresHeading,
      canFocus: canFocus,
      focuses: canFocus ? ReportFocuses.all() : const [],
      focusChoices: canFocus
          ? ReportFocuses.choices(
              chats,
              label: (t) => t.label((k) => k.tr()),
              translate: (k) => k.tr(),
            )
          : const [],
      summary: summary,
      summaryByAi: _aiSummary != null,
      canAiSummary: _chatRepository.canSummarizePeriod && entries.isNotEmpty,
      isWritingSummary: isWritingSummary,
      summaryFailed: summaryFailed,
      digest: _summary.digest(facts),
      selectionKey: selectionKey,
      hasDeviceData: metrics.any((m) => !m.isEmpty),
      hasModel: _chatRepository.hasModel,
      isGenerating: isGenerating,
    );
  }
}
