import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/tag_labels.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a blocked nose is "Cold symptoms", not a diagnosis of flu', () {
    expect(TagLabels.localize('Cold / flu', 'en'), 'Cold symptoms');
    expect(TagLabels.localize('Cold / flu', 'nl'), 'Verkoudheidsklachten');
    // Entries stored under the old labels read the new ones.
    String tr(String key) => key;
    expect(
      const Topic(HealthDomain.respiratory, 'Cold / flu').label(tr),
      'Cold symptoms',
    );
    expect(
      const Topic(HealthDomain.respiratory, 'Verkoudheid / griep').label(tr),
      'Verkoudheidsklachten',
    );
    expect(const Topic(HealthDomain.pain, 'Knee pain').label(tr), 'Knee pain');
  });
}
