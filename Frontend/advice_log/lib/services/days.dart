/// Calendar-day arithmetic that holds on clock-change days, when local
/// midnights are 23 or 25 hours apart and `Duration(days: 1)` or
/// `.inDays` would be off by one.
class Days {
  Days._();

  /// Midnight of [d]'s day.
  static DateTime start(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Midnight [n] calendar days after [d]'s day ([n] may be negative).
  static DateTime add(DateTime d, int n) =>
      DateTime(d.year, d.month, d.day + n);

  /// Whole calendar days from [a]'s day to [b]'s day.
  static int between(DateTime a, DateTime b) => DateTime.utc(
    b.year,
    b.month,
    b.day,
  ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

  /// The longest run in [times]: the most calendar days in a row with at
  /// least one of them, and the day it started (the earliest run of that
  /// length). Every screen that says "days in a row" uses this. Zero days
  /// and no start without any.
  static ({int days, DateTime? start}) longestRun(Iterable<DateTime> times) {
    final days = {for (final t in times) start(t)}.toList()..sort();
    if (days.isEmpty) return (days: 0, start: null);
    var best = 1, run = 1;
    var bestStart = days.first, runStart = days.first;
    for (var i = 1; i < days.length; i++) {
      if (between(days[i - 1], days[i]) == 1) {
        run++;
      } else {
        run = 1;
        runStart = days[i];
      }
      if (run > best) {
        best = run;
        bestStart = runStart;
      }
    }
    return (days: best, start: bestStart);
  }

  /// The run going on now: calendar days in a row with one of [times],
  /// ending today, or yesterday when today has none yet.
  static int currentRun(Iterable<DateTime> times, {required DateTime now}) {
    final days = {for (final t in times) start(t)};
    var day = start(now);
    if (!days.contains(day)) day = add(day, -1);
    var count = 0;
    while (days.contains(day)) {
      count++;
      day = add(day, -1);
    }
    return count;
  }
}
