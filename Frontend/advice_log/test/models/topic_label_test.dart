import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String tr(String key) => key == 'domain.pain' ? 'Pain' : key;

  test('"It hurts" names the pain, not "Hurts"', () {
    for (final tag in ['Hurts', 'it hurts', 'Sore', 'doet pijn']) {
      expect(const Topic(HealthDomain.pain, '').label(tr), 'Pain');
      expect(Topic(HealthDomain.pain, tag).label(tr), 'Pain', reason: tag);
    }
  });

  test('a named complaint keeps its name', () {
    expect(const Topic(HealthDomain.pain, 'Knee pain').label(tr), 'Knee pain');
  });
}
