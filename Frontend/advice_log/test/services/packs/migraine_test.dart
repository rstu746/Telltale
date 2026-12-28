import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/packs/migraine.dart';
import 'package:flutter_test/flutter_test.dart';

/// Chloe's March: three attacks (one of two days), a tension headache,
/// triptans and a paracetamol, a period at both ends of the month.
final chloe = <(int, HealthDomain, String, int?, String)>[
  (2, HealthDomain.general, 'Period', null, 'period started today'),
  (
    3,
    HealthDomain.headache,
    'Migraine',
    8,
    'here we go again, migraine, throbbing both sides 8/10, vomited once, '
        'took sumatriptan',
  ),
  (
    4,
    HealthDomain.digestive,
    'Nausea',
    5,
    'migraine day 2, still nauseous, took sumatriptan',
  ),
  (
    12,
    HealthDomain.headache,
    'Headache',
    4,
    'headache 4/10 after bad sleep and stress at work, paracetamol',
  ),
  (
    20,
    HealthDomain.headache,
    'Headache',
    7,
    'migraine with aura, zigzag lines then headache 7/10, rizatriptan',
  ),
  (
    22,
    HealthDomain.headache,
    'Migraine',
    6,
    'migraine again, curtains shut, sensitive to light, sumatriptan',
  ),
  (23, HealthDomain.headache, 'Migraine', 4, 'still there, day 2'),
  (30, HealthDomain.pain, 'Period cramps', 5, 'period day 1, cramps'),
  (31, HealthDomain.general, 'Period', null, 'day 2 of my period'),
];

List<Chat> chloeEntries() => [
  for (final (day, domain, tag, sev, text) in chloe)
    Chat(
      id: 'c$day',
      title: text,
      createdAt: DateTime(2026, 3, day, 9),
      domainId: domain.name,
      tag: tag,
      severity: sev,
      // Tapped on the receipt: a rating the user gave.
      ratings: {
        if (sev != null) ComplaintCounts.keyOf(Topic(domain, tag)): sev,
      },
    ),
];

final suma = Medicine(
  id: 'm1',
  name: 'Sumatriptan',
  dose: '50 mg',
  kind: MedicineKind.asNeeded,
  added: DateTime(2026, 1, 1),
);

HeadacheStats chloeStats() => HeadacheStats.of(
  entries: chloeEntries(),
  textOf: (c) => c.title,
  from: DateTime(2026, 3, 1),
  to: DateTime(2026, 3, 31),
  medicines: [suma],
  doses: [Dose(id: 'd1', medicineId: 'm1', at: DateTime(2026, 3, 3, 10))],
);

void main() {
  test("Chloe's month: migraine days, attacks and day 2", () {
    final s = chloeStats();
    expect(s.migraineDays.map((d) => d.day).toList()..sort(), [
      3,
      4,
      20,
      22,
      23,
    ]);
    expect(s.headacheDays, hasLength(6));
    expect(s.attacks, hasLength(3));
    expect(s.attacks.first.days, 2);
    expect(s.attacks.first.worst, 8);
    expect(s.attacks.last.days, 2);
    expect(s.attacks[1].worst, 7);
  });

  test('acute medicine days by name, a marked dose counted once', () {
    final s = chloeStats();
    expect(
      {for (final e in s.acuteDays.entries) e.key: e.value.length},
      {'Sumatriptan': 3, 'Rizatriptan': 1, 'Paracetamol': 1},
    );
    expect(s.anyAcuteDays, hasLength(5));
  });

  test('nausea, vomiting and light belong to the attack', () {
    final s = chloeStats();
    expect(s.features, {'vomiting': 1, 'nausea': 1, 'light': 1});
    expect(s.neuro.single.$2, 'aura');
    expect(s.neuro.single.$1.day, 20);
    expect(s.mentioned['stress'], 1);
  });

  test('period days for the grid', () {
    final s = chloeStats();
    expect(s.periodDays.map((d) => d.day).toList()..sort(), [2, 30, 31]);
  });

  test('a negated triptan is not a triptan day', () {
    expect(MigraineWords.inText('did not take sumatriptan'), isEmpty);
    expect(MigraineWords.inText('took rizatriptan'), {'Rizatriptan'});
    expect(MigraineWords.nameOf('Co-codamol 30/500'), 'Co-codamol');
    expect(MigraineWords.nameOf('Propranolol'), isNull);
  });
}
