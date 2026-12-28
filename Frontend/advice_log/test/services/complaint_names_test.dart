import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

String Function(String) _strings(String lang) {
  final data = jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
  );
  return (key) {
    Object? node = data;
    for (final part in key.split('.')) {
      if (node is! Map || !node.containsKey(part)) return key;
      node = node[part];
    }
    return node is Map ? node['other'] as String : node as String;
  };
}

Chat _e(
  String id,
  String domain,
  String tag, {
  List<(String, String)> others = const [],
  int? severity,
}) => Chat(
  id: id,
  title: tag,
  createdAt: DateTime(2026, 11, 20, 9),
  domainId: domain,
  tag: tag,
  severity: severity,
  otherDomainIds: [for (final o in others) o.$1],
  otherTags: [for (final o in others) o.$2],
);

void main() {
  final en = _strings('en');
  final nl = _strings('nl');
  tearDown(ComplaintNames.forget);

  group('one name per complaint', () {
    test('the journal\'s usual name, a plain body name first', () {
      ComplaintNames.learn([
        _e('1', 'pain', 'Shin soreness'),
        _e('2', 'injury', 'Shin injury'),
        _e('3', 'injury', 'Shin injury'),
        _e('4', 'pain', 'Shin pain'),
      ]);
      final key = ComplaintCounts.keyOf(
        const Topic(HealthDomain.pain, 'Shin soreness'),
      );
      expect(key, 'body:shin');
      // Every label of the shin reads the same, also a one-off.
      for (final logged in ['Shin soreness', 'Shin pain', 'Shin injury']) {
        expect(ComplaintNames.forKey(key, logged, en), 'Shin injury');
      }
    });

    test('Dutch: "Slechte slaap" and "Slecht slapen" are one name', () {
      ComplaintNames.learn([
        _e('1', 'sleep', 'Slecht slapen'),
        _e('2', 'sleep', 'Slechte slaap'),
      ]);
      final a = ComplaintNames.of(
        const Topic(HealthDomain.sleep, 'Slecht slapen'),
        nl,
      );
      final b = ComplaintNames.of(
        const Topic(HealthDomain.sleep, 'Slechte slaap'),
        nl,
      );
      expect(a, b);
      expect(a, nl('complaints.names.sleep'));
      expect(
        ComplaintNames.of(const Topic(HealthDomain.sleep, 'Poor sleep'), en),
        en('complaints.names.sleep'),
      );
    });

    test('Dutch body names: "Kniepijn" over a one-off "Knie zeurt"', () {
      ComplaintNames.learn([
        _e('1', 'pain', 'Kniepijn'),
        _e('2', 'pain', 'Knie zeurt'),
        _e('3', 'pain', 'Knie zeurt'),
      ]);
      expect(
        ComplaintNames.of(const Topic(HealthDomain.pain, 'Knie zeurt'), nl),
        'Kniepijn',
      );
    });

    test('a migraine stays a migraine', () {
      expect(
        ComplaintNames.of(const Topic(HealthDomain.headache, 'Migraine'), en),
        'Migraine',
      );
      expect(
        ComplaintNames.of(const Topic(HealthDomain.headache, 'Headache'), en),
        en('complaints.names.headache'),
      );
    });

    test('panic is its own complaint, not stress', () {
      final panic = ComplaintCounts.keyOf(
        const Topic(HealthDomain.mental, 'Panic attack'),
      );
      final paniek = ComplaintCounts.keyOf(
        const Topic(HealthDomain.mental, 'Paniekaanval'),
      );
      final stress = ComplaintCounts.keyOf(
        const Topic(HealthDomain.mental, 'Stress'),
      );
      expect(panic, 'panic');
      expect(paniek, 'panic');
      expect(stress, isNot('panic'));
    });

    test('context keeps its own label', () {
      expect(
        ComplaintNames.of(const Topic(HealthDomain.nutrition, 'Coffee'), en),
        'Coffee',
      );
    });

    test('forgotten with the data', () {
      ComplaintNames.learn([_e('1', 'pain', 'Knee pain')]);
      expect(ComplaintNames.learned('body:knee'), 'Knee pain');
      ComplaintNames.forget();
      expect(ComplaintNames.learned('body:knee'), isNull);
    });
  });

  group('severity per complaint, on 0-10', () {
    final ankle = Topic(HealthDomain.injury, 'Ankle injury');
    final achilles = Topic(HealthDomain.pain, 'Achilles pain');
    final both = [
      (key: ComplaintCounts.keyOf(ankle), topic: ankle),
      (key: ComplaintCounts.keyOf(achilles), topic: achilles),
    ];
    final entry = _e(
      'a',
      'injury',
      'Ankle injury',
      others: [('pain', 'Achilles pain')],
      severity: 3,
    );

    test('a number goes to the complaint it was written about', () {
      final s = ComplaintSeverity.ofEntry(
        entry,
        'Ankle about 6/10 today, achilles is fine',
        both,
      );
      expect(s, {'body:ankle': 6});
    });

    test('Dutch: "6 van de 10" and "zo\'n 3"', () {
      final s = ComplaintSeverity.ofEntry(
        entry,
        'Enkel 6 van de 10. Achilles zo\'n 3',
        both,
      );
      expect(s, {'body:ankle': 6, 'body:achilles': 3});
    });

    test('a bare number as a reply goes to the complaint before it', () {
      final s = ComplaintSeverity.ofEntry(
        entry,
        'My achilles is sore${ComplaintTimeline.messageBreak}7',
        both,
      );
      expect(s, {'body:achilles': 7});
    });

    test('"4/5" counts as 8/10; not a distance or a time', () {
      expect(ComplaintSeverity.ofEntry(entry, 'ankle 4/5', both), {
        'body:ankle': 8,
      });
      // "about 5 km", "around 6 o clock": not ratings. The stored entry
      // severity (3 of 10) is for the main complaint only.
      expect(
        ComplaintSeverity.ofEntry(
          entry,
          'walked about 5 km, ankle and achilles sore around 6 o clock',
          both,
        ),
        {'body:ankle': 3},
      );
    });
  });
}
