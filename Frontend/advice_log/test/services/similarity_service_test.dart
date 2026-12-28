import 'package:advice_log/models/chat.dart';
import 'package:advice_log/services/similarity_service.dart';
import 'package:flutter_test/flutter_test.dart';

Chat _chat(
  String id,
  String title, {
  String? domain,
  String? tag,
  int day = 1,
  List<String> otherDomains = const [],
  List<String> otherTags = const [],
}) => Chat(
  id: id,
  title: title,
  createdAt: DateTime(2026, 11, day),
  domainId: domain,
  tag: tag,
  otherDomainIds: otherDomains,
  otherTags: otherTags,
);

List<String> _ids(List<RelatedEntry> r) => [for (final e in r) e.chat.id];

void main() {
  final service = SimilarityService();

  test('the same complaint is found, whatever the words', () {
    final results = service.findRelated(
      current: _chat('c', 'Back', domain: 'pain', tag: 'Lower back pain'),
      currentText: 'stiff after lifting boxes',
      candidates: [
        _chat('a', 'Gardening', domain: 'pain', tag: 'Back pain'),
        _chat('b', 'Slept badly', domain: 'sleep', tag: 'Insomnia'),
      ],
      documents: {'a': 'sore after weeding', 'b': 'stiff, could not sleep'},
    );
    expect(_ids(results), ['a']);
  });

  test('words in common without the same complaint are not enough', () {
    // A good breakfast once came up as "similar" to a sore throat
    // because both mentioned the morning, the gym and "more".
    final results = service.findRelated(
      current: _chat(
        'c',
        'Good breakfast',
        domain: 'general',
        tag: 'General Health',
      ),
      currentText:
          'Feeling more awake this morning, had a good breakfast of eggs - '
          '500 calories, 30g protein. Off to the gym after this',
      candidates: [
        _chat(
          'a',
          'Sore throat tiredness',
          domain: 'respiratory',
          tag: 'Sore throat',
        ),
      ],
      documents: {
        'a':
            'Woke up with a sore throat and feeling tired this morning, '
            'skipped the gym. A bit more tired than usual',
      },
    );
    expect(results, isEmpty);
  });

  test('different complaints with the same words do not match', () {
    final results = service.findRelated(
      current: _chat('c', 'Chest', domain: 'heart', tag: 'Chest discomfort'),
      currentText: 'pain again after the gym this morning',
      candidates: [_chat('a', 'Back', domain: 'pain', tag: 'Lower back pain')],
      documents: {'a': 'pain again after the gym this morning'},
    );
    expect(results, isEmpty);
  });

  test('a second topic counts, and most in common comes first', () {
    final results = service.findRelated(
      current: _chat(
        'c',
        'Cold',
        domain: 'respiratory',
        tag: 'Sore throat',
        otherDomains: ['headache'],
        otherTags: ['Headache'],
      ),
      currentText: 'sore throat and a headache',
      candidates: [
        _chat('older', 'Throat', domain: 'respiratory', tag: 'Cough', day: 2),
        _chat('newer', 'Throat', domain: 'respiratory', tag: 'Cold', day: 9),
        _chat(
          'both',
          'Flu',
          domain: 'headache',
          tag: 'Headache',
          otherDomains: ['respiratory'],
          otherTags: ['Sore throat'],
          day: 1,
        ),
        _chat('other', 'Knee', domain: 'injury', tag: 'Knee sprain'),
      ],
      documents: const {},
    );
    expect(_ids(results), ['both', 'newer', 'older']);
  });

  test('entries without a complaint have nothing to compare', () {
    final results = service.findRelated(
      current: _chat('c', 'Run', domain: 'fitness', tag: 'Running'),
      currentText: 'went running 5k',
      candidates: [_chat('x', 'Run', domain: 'fitness', tag: 'Running')],
      documents: {'x': 'went running 5k'},
    );
    expect(results, isEmpty);
  });
}
