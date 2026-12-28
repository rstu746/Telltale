import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/symptom_patterns.dart';
import 'package:flutter_test/flutter_test.dart';

String Function(String, {Map<String, String>? args}) _english() {
  final data = jsonDecode(
    File('assets/translations/en.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      node = (node as Map)[part];
    }
    var text = node as String;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

Chat _e(
  String id,
  int day,
  String domain,
  String tag, {
  List<(String, String)> others = const [],
  Map<String, String> links = const {},
}) => Chat(
  id: id,
  title: tag,
  createdAt: DateTime(2026, 11, day, 9),
  domainId: domain,
  tag: tag,
  otherDomainIds: [for (final o in others) o.$1],
  otherTags: [for (final o in others) o.$2],
  conditionLinks: links,
);

void main() {
  final patterns = SymptomPatterns(translate: _english());

  test('what came up together, and what was mentioned around it', () {
    final entries = [
      for (final day in [2, 6, 10, 14])
        _e(
          'd$day',
          day,
          'headache',
          'Dizziness',
          others: [('heart', 'Racing heart')],
        ),
      _e('d18', 18, 'headache', 'Dizziness'),
    ];
    final words = {
      'd2': 'dizzy and heart racing after standing at the bus stop',
      'd6': 'so hot today, dizzy and my heart was pounding',
      'd10': 'stood in the queue, heart racing, dizzy',
      'd14': 'dizzy and racing heart when I stand up',
      'd18': 'bit dizzy after standing',
    };
    final found = patterns.find(entries, words: words).map((p) => p.text);
    expect(
      found,
      contains(
        'Dizziness and racing heart were logged together in 4 of 4 entries.',
      ),
    );
    expect(
      found,
      contains('You mentioned standing in 4 of 5 entries with dizziness.'),
    );
  });

  test('one complaint the day after another', () {
    final entries = [
      for (final day in [3, 9, 15, 21]) ...[
        _e('s$day', day, 'sleep', 'Poor sleep'),
        _e('h$day', day + 1, 'headache', 'Headache'),
      ],
    ];
    expect(
      patterns.find(entries).map((p) => p.text),
      contains('Headache was logged the day after poor sleep 4 of 4 times.'),
    );
  });

  test('complaints linked to POTS are named under it', () {
    final linked = {'dizziness': 'POTS', 'body:back': 'POTS'};
    final entries = [
      for (final day in [1, 5, 9])
        _e(
          'p$day',
          day,
          'headache',
          'Dizziness',
          others: [('pain', 'Back pain')],
          links: linked,
        ),
    ];
    expect(
      patterns.find(entries).map((p) => p.text),
      contains(
        'POTS · Dizziness and POTS · Back were logged together in 3 of 3 '
        'entries.',
      ),
    );
    // And counted under POTS, not under pain.
    expect(ComplaintCounts.perCondition(entries).single.value, 3);
    expect(
      ComplaintCounts.perDomain(entries).map((e) => e.key.id),
      isNot(contains('pain')),
    );
  });

  test('low mood on the days of a complaint, from check-ins', () {
    final entries = [
      for (final day in [4, 8, 12]) _e('m$day', day, 'digestive', 'Bloating'),
    ];
    final checkIns = [
      for (final day in [4, 8, 12, 13, 14])
        CheckIn(
          day: '2026-11-$day',
          mood: day <= 12 ? 2 : 4,
          energy: 3,
          timestamp: DateTime(2026, 11, day, 20),
        ),
    ];
    expect(
      patterns.find(entries, checkIns: checkIns).map((p) => p.text),
      contains('On 3 of 3 days with bloating, your mood check-in was low.'),
    );
  });

  test('a coincidence is not a pattern', () {
    final entries = [
      _e('a', 1, 'headache', 'Headache', others: [('digestive', 'Nausea')]),
      _e('b', 5, 'headache', 'Headache'),
      _e('c', 9, 'headache', 'Headache'),
      _e('d', 12, 'digestive', 'Nausea'),
      _e('e', 15, 'digestive', 'Nausea'),
    ];
    expect(patterns.find(entries), isEmpty);
  });
}
