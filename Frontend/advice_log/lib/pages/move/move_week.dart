import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';

/// Active days this week against the weekly goal, shared by Home and Move.
abstract final class MoveWeek {
  /// The Monday of a week the user paused the goal (rest or ill).
  static const String pauseKey = 'movePausedWeek';

  /// Days a week to be active: the sessions in the plan, or 3 without one.
  static int goalDays(List<PlanGoal> plan) {
    if (plan.isEmpty) return 3;
    final sum = plan.fold<int>(0, (a, g) => a + g.perWeek);
    return sum.clamp(1, 7);
  }

  /// Days with at least one session in [week].
  static int activeDays(ExerciseWeek week) =>
      {for (final s in week.sessions) Days.start(s.at)}.length;

  /// Days with at least one session in [sessions].
  static int activeDaysIn(Iterable<ExerciseSession> sessions) =>
      {for (final s in sessions) Days.start(s.at)}.length;

  static String _id(DateTime weekStart) {
    final d = Days.start(weekStart);
    return '${d.year}-${d.month}-${d.day}';
  }

  static bool paused(DateTime weekStart) =>
      Database.getSetting<String>(pauseKey) == _id(weekStart);

  static Future<void> setPaused(DateTime weekStart, bool on) =>
      Database.setSetting(pauseKey, on ? _id(weekStart) : '');
}
