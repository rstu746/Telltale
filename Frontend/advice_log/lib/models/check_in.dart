import 'package:hive/hive.dart';

part 'check_in.g.dart';

/// A day's levels: mood, energy and sleep, each 0 to 10 with 10 best,
/// from the quick check-in or from the words ("energie 1/10").
@HiveType(typeId: 2)
class CheckIn extends HiveObject {
  /// Day key in `yyyy-MM-dd` format; one check-in per day.
  @HiveField(0)
  final String day;

  /// 0 (very low) .. 10 (very good); null when not given. Check-ins from
  /// before were 1–5 and were doubled once ([Database] migrates them).
  @HiveField(1)
  final int? mood;

  /// 0 (exhausted) .. 10 (full of energy); null when not given.
  @HiveField(2)
  final int? energy;

  @HiveField(3)
  final DateTime timestamp;

  @HiveField(4)
  final String? note;

  /// 0 (very bad night) .. 10 (slept very well); null when not given.
  @HiveField(5)
  final int? sleep;

  /// The levels ("mood", "energy", "sleep") the user set by hand: a change
  /// of an entry never takes those away. The others came from words.
  @HiveField(6)
  final List<String> byHand;

  CheckIn({
    required this.day,
    this.mood,
    this.energy,
    required this.timestamp,
    this.note,
    this.sleep,
    this.byHand = const [],
  });

  CheckIn copyWith({
    int? mood,
    int? energy,
    int? sleep,
    DateTime? timestamp,
    List<String>? byHand,
  }) => CheckIn(
    day: day,
    mood: mood ?? this.mood,
    energy: energy ?? this.energy,
    sleep: sleep ?? this.sleep,
    timestamp: timestamp ?? this.timestamp,
    note: note,
    byHand: byHand ?? this.byHand,
  );

  static String dayKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}
