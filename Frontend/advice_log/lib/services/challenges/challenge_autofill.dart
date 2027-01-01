import 'dart:math';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/services/challenges/challenge_progress.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/question_router.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

/// Fills in the parts of a running challenge the app already knows: a diary
/// entry on a day that has one, and the minutes of exercise (from the health
/// app, the Exercise tab or an entry). It adds up what is there and guesses
/// nothing: exercise without a length counts for no minutes.
class ChallengeAutofill {
  ChallengeAutofill(
    this._trackers, {
    required this._entries,
    required this._sessions,
  });

  final TrackerRepository _trackers;
  final List<Chat> Function() _entries;
  final List<ExerciseSession> Function() _sessions;

  /// Watches often reach the health app days late, so the last days are
  /// looked at again.
  static const int daysBack = 14;

  /// Brings the challenges up to date. Never throws: it runs next to
  /// saving an entry.
  Future<void> refresh() async {
    try {
      final now = clock.now();
      final today = Days.start(now);
      final parts = [
        for (final t in _trackers.challenges(includeOver: true))
          if (t.auto != null) t,
      ];
      if (parts.isEmpty) return;
      final written = <String>{};
      if (parts.any((t) => t.auto == TrackerAuto.entry)) {
        for (final c in _entries()) {
          if (!QuestionRouter.isPureQuestion(c)) {
            written.add(CheckIn.dayKey(c.createdAt));
          }
        }
      }
      final minutes = <String, int>{};
      if (parts.any((t) => t.auto == TrackerAuto.exercise)) {
        for (final s in _sessions()) {
          if (!s.activity.isExercise) continue;
          final day = CheckIn.dayKey(s.at);
          minutes[day] = (minutes[day] ?? 0) + s.minutes;
        }
      }
      await _trackers.fillIn({
        for (final t in parts)
          t.id: {
            for (var i = 0; i < daysBack; i++)
              if (Days.add(today, -i) case final d
                  when ChallengeProgress.covers(t, d))
                CheckIn.dayKey(d): switch (t.auto!) {
                  TrackerAuto.entry =>
                    written.contains(CheckIn.dayKey(d)) ? 1.0 : null,
                  TrackerAuto.exercise => _minutes(
                    t,
                    d,
                    minutes[CheckIn.dayKey(d)] ?? 0,
                    isToday: i == 0,
                  ),
                },
          },
      });
    } catch (e) {
      debugPrint('Challenge autofill failed: $e');
    }
  }

  /// A past day keeps the most it had: disconnecting the health app takes
  /// its data away, not what was done.
  double? _minutes(
    Tracker t,
    DateTime day,
    int found, {
    required bool isToday,
  }) {
    final had = isToday ? 0 : (_trackers.valueOn(t.id, day: day) ?? 0).round();
    final n = max(had, found);
    return n == 0 ? null : n.toDouble();
  }
}
