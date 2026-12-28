import 'package:advice_log/models/chat.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/insights_calculator.dart';
import 'package:flutter_test/flutter_test.dart';

// Run with TZ=Europe/London to see the clock change; the results hold in
// any zone.
void main() {
  test('calendar days across the spring clock change', () {
    final before = DateTime(2026, 3, 28);
    final after = DateTime(2026, 3, 30);
    expect(Days.between(before, after), 2);
    expect(Days.add(before, 1), DateTime(2026, 3, 29));
    expect(Days.add(after, -1), DateTime(2026, 3, 29));
    expect(Days.between(DateTime(2026, 10, 24, 23), DateTime(2026, 10, 26)), 2);
  });

  test('a streak over the clock change is not broken', () {
    final streak = InsightsCalculator.streak(
      chats: [
        for (var d = 26; d <= 31; d++)
          Chat(id: '$d', title: 'x', createdAt: DateTime(2026, 3, d, 9)),
      ],
      checkIns: const [],
      now: DateTime(2026, 3, 31, 12),
    );
    expect(streak, 6);
  });
}
