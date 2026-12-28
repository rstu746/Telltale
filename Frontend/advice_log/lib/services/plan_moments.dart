import 'dart:convert';

import 'package:advice_log/services/patterns/pattern_finder.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:clock/clock.dart';

/// When the app talks about plans, and nowhere else. Never on or near a
/// safety message, never a blur or a badge.
enum PlanMoment {
  /// No trial and no plan yet: one quiet line offering the free trial.
  startTrial,

  /// Day 25 of the trial: what it made so far, then the plans. Once.
  trialSummary,

  /// A set appointment is 3 days away or less: the report is ready. Once
  /// per appointment, only without a plan.
  appointment,

  /// The trial has ended: the plans, once.
  trialEnded,

  /// After that: a single quiet line.
  quietLine,
}

/// What the trial made, in counts: "41 entries, 1 pattern, 2 reports".
class TrialSummary {
  const TrialSummary({
    required this.entries,
    required this.patterns,
    required this.reports,
  });

  final int entries;
  final int patterns;
  final int reports;
}

/// Works out which [PlanMoment] is due, and keeps what was shown.
abstract final class PlanMoments {
  static const String shownKey = 'planMomentsShown';
  static const String reportsKey = 'reportsMade';
  static const String nextAppointmentKey = 'nextAppointment';

  /// The trial day from which its summary shows.
  static const int summaryDay = 25;

  /// Days before a set appointment that its moment shows.
  static const int appointmentDays = 3;

  static const String firstUseKey = 'firstUseDay';
  static const String offerShownKey = 'trialOfferShownDay';
  static const String offerClosedKey = 'trialOfferClosed';

  /// Days after the app was first used that the trial is offered on Home.
  static const int offerDays = 7;

  /// The moment to show now, if any. The trial offer ([PlanMoment.
  /// startTrial]) only in the first [offerDays] days, on the first run of
  /// the app each day ([startRun]), and never after its × ([closeOffer]).
  static PlanMoment? due(PlusService plus) {
    if (plus.hasPlan) return null;
    final now = clock.now();
    final today = DateTime(now.year, now.month, now.day);
    if (nextAppointment case final next?) {
      final days = DateTime(
        next.year,
        next.month,
        next.day,
      ).difference(today).inDays;
      if (days >= 0 &&
          days <= appointmentDays &&
          !_shown.contains(_appointmentTag(next))) {
        return PlanMoment.appointment;
      }
    }
    if (plus.trialStarted == null) {
      return offerNow ? PlanMoment.startTrial : null;
    }
    if (plus.trialOver) {
      return _shown.contains(PlanMoment.trialEnded.name)
          ? PlanMoment.quietLine
          : PlanMoment.trialEnded;
    }
    final day = plus.trialDay ?? 0;
    if (day >= summaryDay && !_shown.contains(PlanMoment.trialSummary.name)) {
      return PlanMoment.trialSummary;
    }
    return null;
  }

  /// Marks [moment] as seen ("Not now" or "See plans"), so it is not shown
  /// again. The quiet line and the trial offer stay.
  static Future<void> dismiss(PlanMoment moment) async {
    final tag = switch (moment) {
      PlanMoment.appointment =>
        nextAppointment == null ? null : _appointmentTag(nextAppointment!),
      PlanMoment.trialSummary || PlanMoment.trialEnded => moment.name,
      PlanMoment.startTrial || PlanMoment.quietLine => null,
    };
    if (tag == null) return;
    await Database.setSetting(shownKey, jsonEncode([..._shown, tag]));
  }

  /// Whether the trial offer shows in this run of the app: worked out
  /// once, when it starts ([startRun]); [offerDue] until then.
  static bool? _offerThisRun;

  /// The trial offer shows now: not closed, and due in this run.
  static bool get offerNow =>
      !(Database.getSetting<bool>(offerClosedKey) ?? false) &&
      (_offerThisRun ?? offerDue());

  /// Whether the trial offer is due: in the first [offerDays] days and not
  /// shown on an earlier run today.
  static bool offerDue() {
    final today = _dayOf(clock.now());
    if (today.difference(firstUse()).inDays >= offerDays) return false;
    return Database.getSetting<String>(offerShownKey) != _iso(today);
  }

  /// When the app starts: notes the first day of use, and whether the
  /// trial offer shows in this run (then not again until tomorrow).
  static Future<void> startRun() async {
    await noteFirstUse();
    final offer = offerDue();
    _offerThisRun = offer;
    if (offer) {
      await Database.setSetting(offerShownKey, _iso(_dayOf(clock.now())));
    }
  }

  /// Forgets what [startRun] worked out (tests).
  static void resetRun() => _offerThisRun = null;

  /// The × on the trial offer: not on Home again. The plans stay in Me.
  static Future<void> closeOffer() => Database.setSetting(offerClosedKey, true);

  /// The day the app was first used: the first day it noted
  /// ([noteFirstUse]) or the first journal entry, whichever is earlier;
  /// today before either.
  static DateTime firstUse() {
    var first = _dayOf(clock.now());
    if (DateTime.tryParse(Database.getSetting<String>(firstUseKey) ?? '')
        case final noted? when noted.isBefore(first)) {
      first = noted;
    }
    for (final c in Database.getAllChats()) {
      if (ComplaintCounts.isJournalEntry(c) && c.createdAt.isBefore(first)) {
        first = _dayOf(c.createdAt);
      }
    }
    return first;
  }

  /// Notes today as the first day of use, unless one is noted already.
  static Future<void> noteFirstUse() async {
    if (Database.getSetting<String>(firstUseKey) != null) return;
    await Database.setSetting(firstUseKey, _iso(_dayOf(clock.now())));
  }

  static DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

  static String _iso(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static Set<String> get _shown {
    try {
      final list = jsonDecode(Database.getSetting<String>(shownKey) ?? '[]');
      return {for (final s in list as List) '$s'};
    } catch (_) {
      return const {};
    }
  }

  static String _appointmentTag(DateTime d) =>
      'appointment:${d.year}-${d.month}-${d.day}';

  // ---------------------------------------------------------------- Counts

  /// A report copied, shared or saved as a PDF.
  static Future<void> countReport() =>
      Database.setSetting(reportsKey, reports + 1);

  static int get reports => Database.getSetting<int>(reportsKey) ?? 0;

  /// What the trial made: journal entries written since it started, the
  /// patterns that pass the checks now, and the reports made.
  /// [patterns] is for tests; by default the pattern finder runs once.
  static Future<TrialSummary> summary(
    PlusService plus, {
    Future<int> Function()? patterns,
  }) async {
    final from = plus.trialStarted;
    final chats = Database.getAllChats();
    final entries = chats
        .where(
          (c) =>
              ComplaintCounts.isJournalEntry(c) &&
              (from == null || !c.createdAt.isBefore(from)),
        )
        .length;
    int found;
    try {
      found = await (patterns ?? _patternsNow)();
    } catch (_) {
      found = 0;
    }
    return TrialSummary(entries: entries, patterns: found, reports: reports);
  }

  static Future<int> _patternsNow() async {
    if (!getIt.isRegistered<ChatRepository>() ||
        !getIt.isRegistered<CheckInRepository>()) {
      return 0;
    }
    final run = await PatternFinder.run(
      chats: getIt<ChatRepository>(),
      checkIns: getIt<CheckInRepository>(),
      health: getIt.isRegistered<HealthRepository>()
          ? getIt<HealthRepository>()
          : null,
    );
    return run.report.patterns.length;
  }

  // ------------------------------------------------------ Next appointment

  /// The next appointment the user set, or null.
  static DateTime? get nextAppointment =>
      DateTime.tryParse(Database.getSetting<String>(nextAppointmentKey) ?? '');

  static Future<void> setNextAppointment(DateTime? day) => Database.setSetting(
    nextAppointmentKey,
    day == null
        ? null
        : DateTime(day.year, day.month, day.day).toIso8601String(),
  );
}
