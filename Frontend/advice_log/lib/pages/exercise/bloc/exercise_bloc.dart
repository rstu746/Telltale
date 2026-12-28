import 'package:advice_log/services/access.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/programme.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/repositories/programme_repository.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/complaint_finder.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/programmes.dart';
import 'package:advice_log/services/tag_labels.dart';
import 'package:advice_log/services/training_insights.dart';
import 'package:advice_log/services/translator.dart';
import 'package:clock/clock.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

abstract class ExerciseEvent {}

/// Reads the sessions, the plan and the journal again. [languageCode]
/// keeps the last one when null.
class LoadExerciseEvent extends ExerciseEvent {
  LoadExerciseEvent({this.languageCode});

  final String? languageCode;
}

abstract class ExerciseState {}

class ExerciseLoadingState extends ExerciseState {}

/// Everything the Exercise tab shows, worked out once per load.
class ExerciseReadyState extends ExerciseState {
  ExerciseReadyState({
    required this.week,
    required this.plan,
    required this.all,
    required this.recent,
    required this.today,
    required this.yesterday,
    required this.routines,
    required this.fromJournal,
    required this.lastWeekKm,
    required this.alarms,
    required this.freshInjury,
    required this.pains,
    required this.painInLegs,
    required this.weeklyMinutes,
    required this.bests,
    required this.readiness,
    required this.weeklyDistance,
    required this.loadComplaints,
    required this.loadLines,
    required this.showKcal,
    required this.miles,
    required this.programmesUnlocked,
    required this.programme,
    required this.programmeProgress,
    required this.isPlus,
    required this.healthConnected,
    required this.platformName,
    required this.weightKnown,
  });

  final ExerciseWeek week;
  final List<PlanGoal> plan;

  /// Every session, and those of the last 30 days.
  final List<ExerciseSession> all;
  final List<ExerciseSession> recent;
  final List<ExerciseSession> today;
  final List<ExerciseSession> yesterday;

  /// The usual sessions ("Walk · 30 min"), to log again with one tap.
  final List<(Activity, int)> routines;

  /// Exercise written about in the journal this past week without a
  /// length: it counts already, and the time can be added with one tap.
  final List<ExerciseSession> fromJournal;

  /// The distance of the week before this one.
  final double lastWeekKm;

  /// When urgent help was advised in the last four weeks, oldest first,
  /// with what it was about ("Chest pain"): exercise waits for a check.
  final List<(DateTime, String)> alarms;

  /// An injury from today or yesterday ("Sprained ankle"): rest first.
  final String? freshInjury;

  /// Pains and injuries of the last two weeks, newest first (at most 3).
  final List<String> pains;

  /// Whether one of [pains] is in a leg, hip or foot (a run in the plan
  /// then gets an alternative).
  final bool painInLegs;

  final List<(DateTime, int)> weeklyMinutes;
  final List<PersonalBest> bests;
  final List<String> readiness;

  /// Distance per week (empty when there is none at all).
  final List<(DateTime, double, double)> weeklyDistance;

  /// Pains and injuries of the legs, hips and back that started in those
  /// weeks, with the day they started.
  final List<(String, DateTime)> loadComplaints;

  /// What came before them: described, never explained.
  final List<String> loadLines;

  final bool showKcal;
  final bool miles;

  /// Programmes are part of Plus; free users can read the first session.
  final bool programmesUnlocked;

  /// The programme being followed and where the user is in it, or null.
  final Programme? programme;
  final ProgrammeProgress? programmeProgress;
  final bool isPlus;
  final bool healthConnected;
  final String platformName;

  /// Whether the user's weight is known (kcal estimates use a default).
  final bool weightKnown;

  /// The newest alarm, if any.
  DateTime? get alarm => alarms.lastOrNull?.$1;

  /// The first of [pains] in a leg, hip or foot ("Knee pain"), or null.
  String? get legPainLabel =>
      pains.where(ExerciseBloc.legPain.hasMatch).firstOrNull;

  /// Whether today's session of [programme] can go ahead, or only a walk,
  /// or none (the same alarm, sprain and pain rules as the weekly goals).
  ProgrammeStatus statusOf(Programme programme) => Programmes.status(
    programme,
    alarm: alarm != null,
    freshInjury: freshInjury != null,
    painInLegs: painInLegs,
  );

  /// The weeks of [weeklyDistance] in which a complaint started.
  Set<int> get markedWeeks {
    if (weeklyDistance.isEmpty) return const {};
    final first = weeklyDistance.first.$1;
    // Calendar days, so a clock change does not shift a week.
    int weekOf(DateTime d) => Days.between(first, d) ~/ 7;
    return {for (final (_, at) in loadComplaints) weekOf(at)};
  }
}

/// The Exercise tab: the week, the plan, and what the journal says about
/// pains and alarms that should slow the plan down.
///
/// The journal is read once per load, with one [JournalGuide]; new
/// workouts from the health app load it again.
class ExerciseBloc extends Bloc<ExerciseEvent, ExerciseState> {
  ExerciseBloc(
    this._repo,
    this._chats,
    this._checkIns, {
    this._health,
    this._programmes,
    Translate? translate,
    JournalGuide? guide,
  }) : _t = translate ?? defaultTranslate,
       _guide = guide ?? JournalGuide(),
       super(ExerciseLoadingState()) {
    on<LoadExerciseEvent>((event, emit) async {
      _languageCode = event.languageCode ?? _languageCode;
      emit(await _load());
    });
    _health?.updates.addListener(_onHealthUpdate);
  }

  final ExerciseRepository _repo;
  final ChatRepository _chats;
  final CheckInRepository _checkIns;
  final HealthRepository? _health;
  final ProgrammeRepository? _programmes;
  final Translate _t;
  final JournalGuide _guide;
  String _languageCode = 'en';

  // New workouts from the health app, whichever page fetched them.
  void _onHealthUpdate() {
    if (!isClosed) add(LoadExerciseEvent());
  }

  @override
  Future<void> close() {
    _health?.updates.removeListener(_onHealthUpdate);
    return super.close();
  }

  String _tr(String key) => _t(key);

  Future<ExerciseReadyState> _load() async {
    final now = clock.now();
    final all = _repo.allSessions();
    final recent = [
      for (final s in all)
        if (s.at.isAfter(now.subtract(const Duration(days: 30)))) s,
    ];
    final chats = await _chats.getAllChats();
    final plan = _repo.plan;
    final pains = _recentPains(chats, now);
    final isPlus = Access.has;
    final weeks = TrainingInsights.weeklyDistance(
      all,
      now: now,
      weeks: isPlus ? 8 : 4,
    );
    final hasDistance = weeks.any((w) => w.$2 > 0);
    final loadComplaints = hasDistance
        ? _loadComplaints(weeks.first.$1)
        : const <(String, DateTime)>[];
    final miles = ExerciseRepository.miles;
    final insights = TrainingInsights(translate: _t);
    return ExerciseReadyState(
      week: _repo.week(now: now),
      plan: plan,
      all: all,
      recent: recent,
      today: _onDay(recent, now, 0),
      yesterday: _onDay(recent, now, 1),
      routines: _repo.routines(now: now),
      fromJournal: [
        for (final s in all)
          if (s.fromJournal &&
              s.minutes == 0 &&
              s.at.isAfter(now.subtract(const Duration(days: 7))))
            s,
      ],
      lastWeekKm: TrainingInsights.weeklyDistance(
        all,
        now: now,
        weeks: 2,
      ).first.$2,
      alarms: _recentAlarms(chats, now),
      freshInjury: _freshInjury(chats, now),
      pains: pains,
      painInLegs: pains.any(legPain.hasMatch),
      weeklyMinutes: TrainingInsights.weeklyMinutes(all, now: now),
      bests: TrainingInsights.bests(all),
      readiness: insights.readiness(
        all,
        healthDays: _health?.recent(count: 90) ?? const [],
        checkIns: _checkIns.getAll(),
      ),
      weeklyDistance: hasDistance ? weeks : const [],
      loadComplaints: loadComplaints,
      loadLines: hasDistance
          ? insights.loadBeforeComplaints(all, loadComplaints, miles: miles)
          : const [],
      showKcal: ExerciseRepository.showCalories,
      miles: miles,
      programmesUnlocked: Access.has,
      programme: _programmes?.activeProgramme,
      programmeProgress: _programmes?.active,
      isPlus: isPlus,
      healthConnected: _health?.isConnected ?? false,
      platformName: _health?.platformName ?? '',
      weightKnown: _repo.knownWeightKg != null,
    );
  }

  /// Sessions [daysAgo] days before [now] (0 = today).
  static List<ExerciseSession> _onDay(
    List<ExerciseSession> sessions,
    DateTime now,
    int daysAgo,
  ) {
    final day = Days.add(now, -daysAgo);
    return [
      for (final s in sessions)
        if (DateTime(s.at.year, s.at.month, s.at.day) == day) s,
    ];
  }

  /// A pain or injury in a leg, hip or foot.
  static final RegExp legPain = RegExp(
    r'knee|ankle|foot|feet|shin|hip|achilles|calf|leg|hamstring|knie|enkel|'
    r'voet|scheen|heup|kuit|been|hamstring',
    caseSensitive: false,
  );

  /// What an alarm was about, first: chest or breathing before the nausea
  /// that came with it.
  static const _alarmDomains = {
    HealthDomain.heart,
    HealthDomain.respiratory,
    HealthDomain.headache,
    HealthDomain.injury,
  };

  List<(DateTime, String)> _recentAlarms(List<Chat> chats, DateTime now) {
    final since = now.subtract(const Duration(days: 28));
    // "I've had it checked": the plans open up again until a new alarm.
    final checked = ExerciseRepository.alarmChecked;
    final alarms = [
      for (final c in chats)
        if (c.createdAt.isAfter(since) &&
            (checked == null || c.createdAt.isAfter(checked)) &&
            _chats.alarmOf(c)?.kind == 'emergency')
          c,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return [
      for (final c in alarms)
        (
          c.createdAt,
          // In the app's language: "Hoofdpijn", not the English tag.
          switch (c.topics
                  .where((t) => _alarmDomains.contains(t.domain))
                  .firstOrNull ??
              c.topics
                  .where((t) => t.domain != HealthDomain.fitness)
                  .firstOrNull) {
            final t? => ComplaintNames.of(
              Topic(t.domain, TagLabels.localize(t.tag, _languageCode)),
              _tr,
            ),
            null => '',
          },
        ),
    ];
  }

  /// A graze or a cut is no reason to take it easy.
  bool _wound(Chat c) =>
      _guide.detect(_chats.userWords(c)).any((s) => s.id == 'wound');

  /// An injury from today or yesterday ("rolled my ankle at parkrun"):
  /// the first days are for rest, whatever the plan says.
  String? _freshInjury(List<Chat> chats, DateTime now) {
    final since = now.subtract(const Duration(days: 2));
    for (final c in chats.where((c) => c.createdAt.isAfter(since))) {
      if (!ComplaintFinder.describesSuddenInjury(_chats.userWords(c))) {
        continue;
      }
      if (_wound(c)) continue;
      for (final t in c.topics) {
        if (t.domain == HealthDomain.injury && t.tag.isNotEmpty) {
          return t.label(_tr);
        }
      }
    }
    return null;
  }

  /// Pains and injuries logged in the last two weeks ("Shin pain",
  /// "Achilles pain"), newest first, so the plan can say to go easy.
  List<String> _recentPains(List<Chat> chats, DateTime now) {
    final since = now.subtract(const Duration(days: 14));
    final recent = chats.where((c) => c.createdAt.isAfter(since)).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final seen = <String>{};
    final labels = <String>[];
    for (final c in recent) {
      final wound = _wound(c);
      for (final t in c.topics) {
        if (wound && t.domain == HealthDomain.injury) continue;
        if ((t.domain == HealthDomain.pain ||
                t.domain == HealthDomain.injury) &&
            t.tag.isNotEmpty &&
            seen.add(ComplaintCounts.keyOf(t))) {
          labels.add(t.label(_tr));
        }
      }
    }
    return labels.take(3).toList();
  }

  /// Pains and injuries of the legs, hips and back that started since
  /// [first], for the distance chart.
  List<(String, DateTime)> _loadComplaints(DateTime first) => [
    for (final e in _chats.timeline(since: first).episodes)
      if ((e.topic.domain == HealthDomain.pain ||
              e.topic.domain == HealthDomain.injury) &&
          e.key.startsWith('body:') &&
          e.key
              .substring(5)
              .split('+')
              .any(TrainingInsights.loadParts.contains) &&
          !e.start.isBefore(first))
        (e.topic.label(_tr), e.start),
  ];
}

/// [label] as it reads in the middle of a sentence: "Fastest run pace",
/// but "HIIT" stays as it is.
String midSentence(String label) =>
    label.length > 1 && label[1] == label[1].toLowerCase()
    ? label[0].toLowerCase() + label.substring(1)
    : label;
