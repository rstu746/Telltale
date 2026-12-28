import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/levels.dart';
import 'package:clock/clock.dart';

class CheckInRepository {
  CheckIn? getToday() => Database.getCheckInForDay(clock.now());

  /// Today's check-in from the five faces (1–5), stored as levels 0–10.
  /// A sleep level written in an entry today is kept.
  Future<CheckIn> saveToday({required int mood, required int energy}) async {
    final now = clock.now();
    final before = getToday();
    final checkIn = CheckIn(
      day: CheckIn.dayKey(now),
      mood: Levels.fromFiveStep(mood),
      energy: Levels.fromFiveStep(energy),
      sleep: before?.sleep,
      timestamp: now,
      byHand: [
        'mood',
        'energy',
        if (before?.byHand.contains('sleep') ?? false) 'sleep',
      ],
    );
    await Database.saveCheckIn(checkIn);
    return checkIn;
  }

  /// Levels the user wrote in an entry ("energie 1/10"), each 0–10, added
  /// to the check-in of [at]'s day. A level not given is left as it was.
  Future<CheckIn?> saveLevels(
    DateTime at, {
    int? mood,
    int? energy,
    int? sleep,
  }) async {
    if (mood == null && energy == null && sleep == null) return null;
    final before = Database.getCheckInForDay(at);
    // Written after it was set by hand: the words count from now on.
    bool replaced(String level) => switch (level) {
      'mood' => mood != null && mood != before?.mood,
      'energy' => energy != null && energy != before?.energy,
      _ => sleep != null && sleep != before?.sleep,
    };
    final checkIn =
        before?.copyWith(
          mood: mood,
          energy: energy,
          sleep: sleep,
          byHand: [
            for (final l in before.byHand)
              if (!replaced(l)) l,
          ],
        ) ??
        CheckIn(
          day: CheckIn.dayKey(at),
          mood: mood,
          energy: energy,
          sleep: sleep,
          timestamp: at,
        );
    await Database.saveCheckIn(checkIn);
    return checkIn;
  }

  /// Levels written in an entry that is no longer about [at]'s day: taken
  /// off its check-in, unless another value was given there since or the
  /// user set it by hand. [said] is what the day's entries say now: a
  /// level another one gives stays.
  Future<void> takeBackLevels(
    DateTime at, {
    int? mood,
    int? energy,
    int? sleep,
    ({int? mood, int? energy, int? sleep}) said = const (
      mood: null,
      energy: null,
      sleep: null,
    ),
  }) async {
    final before = Database.getCheckInForDay(at);
    if (before == null) return;
    int? left(String level, int? now, int? written, int? other) =>
        written == null || now != written || before.byHand.contains(level)
        ? now
        : other;
    final checkIn = CheckIn(
      day: before.day,
      mood: left('mood', before.mood, mood, said.mood),
      energy: left('energy', before.energy, energy, said.energy),
      sleep: left('sleep', before.sleep, sleep, said.sleep),
      timestamp: before.timestamp,
      note: before.note,
      byHand: before.byHand,
    );
    if (checkIn.mood == null &&
        checkIn.energy == null &&
        checkIn.sleep == null &&
        checkIn.note == null) {
      await before.delete();
    } else {
      await Database.saveCheckIn(checkIn);
    }
  }

  /// Levels written in an entry that is about [at]'s day now: only those
  /// the day doesn't have yet.
  Future<void> addMissingLevels(
    DateTime at, {
    int? mood,
    int? energy,
    int? sleep,
  }) async {
    final has = Database.getCheckInForDay(at);
    await saveLevels(
      at,
      mood: has?.mood == null ? mood : null,
      energy: has?.energy == null ? energy : null,
      sleep: has?.sleep == null ? sleep : null,
    );
  }

  List<CheckIn> getAll() => Database.getAllCheckIns();
}
