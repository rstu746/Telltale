import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/services/body_map/body_atlas.g.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/body_mesh.dart';
import 'package:advice_log/services/body_map/map_questions.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/services/translator.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

Translate _translator(String lang) {
  final data = jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      if (node is! Map || !node.containsKey(part)) return key;
      node = node[part];
    }
    var text = node is Map ? node['other'] as String : node as String;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

List<double> _at(
  String landmark, {
  double dx = 0,
  double dy = 0,
  double dz = 0,
}) {
  final p = BodySpots.landmark(landmark);
  return [p[0] + dx, p[1] + dy, p[2] + dz];
}

/// A dot on the inner side of the left knee, on the vastus medialis.
BodyMark _knee({double dy = 0.02}) => BodyMark(
  region: 'knee',
  side: 'left',
  point: _at('knee_joint_left', dx: -0.04, dy: dy),
  normal: const [-1, 0, 0],
  structure: 'Left vastus medialis',
  concept: 'FMA22432',
  kind: 'muscle',
);

/// A dot on the left temple, on the temporal bone.
BodyMark _temple() {
  final eye = BodySpots.landmark('eye_left');
  return BodyMark(
    region: 'head',
    side: 'left',
    point: [0.075, eye[1] + 0.012, eye[2] - 0.045],
    normal: const [1, 0, 0],
    structure: 'Left temporal bone',
    concept: 'FMA52737',
    kind: 'bone',
  );
}

/// A dot on the stomach, seen from the front.
BodyMark _stomach() => BodyMark(
  region: 'abdomen',
  side: 'left',
  point: _at('navel', dx: 0.03, dy: 0.1),
  normal: const [0, 0, 1],
  structure: 'Stomach',
  concept: 'FMA7148',
  kind: 'stomach',
  layer: BodyLayer.organs,
);

BodyMark _chest() => BodyMark(
  region: 'chest',
  side: 'left',
  point: _at('navel', dx: 0.05, dy: 0.3, dz: 0.03),
  normal: const [0, 0, 1],
  structure: 'Left pectoralis major',
  kind: 'muscle',
);

void main() {
  final en = _translator('en');
  final nl = _translator('nl');

  group('marks in words', () {
    test(
      'a temple: plain words in the app, the bone region for the doctor',
      () {
        final m = _temple();
        expect(BodySpots.describe(m, en), 'left temple');
        expect(
          BodySpots.describe(m, en, anatomy: true),
          'left temple (temporal bone region)',
        );
        expect(BodySpots.describe(m, nl), 'linkerslaap');
        expect(
          BodySpots.describe(m, nl, anatomy: true),
          'linkerslaap (gebied: temporal bone)',
        );
      },
    );

    test('several dots on one knee name the knee once', () {
      final text = BodySpots.describeAll([_knee(), _knee(dy: -0.03)], en);
      expect(text, startsWith('left knee: '));
      expect('knee'.allMatches(text).length, 1);
      expect(text, contains('; '));
      final dutch = BodySpots.describeAll([_knee(), _knee(dy: -0.03)], nl);
      expect(dutch, startsWith('linkerknie: '));
    });

    test('two parts: two sentences', () {
      final text = BodySpots.describeAll([_knee(), _temple()], en);
      expect(text, contains('. Left temple'));
      expect(BodySpots.describeAll(const [], en), '');
    });

    test('a mark keeps its structure through JSON', () {
      for (final m in [_knee(), _temple(), _stomach()]) {
        final back = BodyMark.fromJson(jsonDecode(jsonEncode(m.toJson())));
        expect(back, m);
        expect(back!.concept, m.concept);
        expect(back.kind, m.kind);
        expect(back.layer, m.layer);
      }
      expect(BodyMark.fromJson('nonsense'), isNull);
    });
  });

  test('the neck on the map: front, a side, both sides or the back', () {
    BodyMark neck(double x, List<double> normal, String side) => BodyMark(
      region: 'neck',
      side: side,
      point: [x, 1.45, 0],
      normal: normal,
    );
    final front = neck(0, const [0, 0, 1], 'left');
    final left = neck(0.05, const [1, 0, 0], 'left');
    final right = neck(-0.05, const [-1, 0, 0], 'right');
    final back = neck(0, const [0, 0, -1], 'left');
    String? a(List<BodyMark> m) => MapQuestions.answerFor('neck_where', m);
    expect(a([front]), 'neck_front');
    expect(a([left]), 'left');
    expect(a([right]), 'right');
    expect(a([left, right]), 'both_sides');
    expect(a([back]), 'neck_back');
    expect(MapQuestions.uses('neck_where'), isTrue);
    expect(
      MapQuestions.implied(const Topic(HealthDomain.pain, 'Neck pain'), [left]),
      [('neck_where', 'left')],
    );
  });

  group('a pain placed on the map', () {
    test('Pain on the knee is knee pain, in English and Dutch', () {
      for (final (topic, lang, label) in [
        (const Topic(HealthDomain.pain, 'Pain'), 'en', 'Knee pain'),
        (const Topic(HealthDomain.pain, 'Pijn'), 'nl', 'Kniepijn'),
        (const Topic(HealthDomain.injury, 'Injury'), 'en', 'Knee injury'),
      ]) {
        expect(MapQuestions.isUnplaced(topic), isTrue);
        final r = MapQuestions.refined(topic, [_knee()], lang)!;
        expect(r.tag, label);
        expect(ComplaintCounts.keyOf(r), 'body:knee');
      }
    });

    test('the belly is a stomach ache; the chest stays as it is', () {
      const pain = Topic(HealthDomain.pain, 'Pain');
      final belly = MapQuestions.refined(pain, [_stomach()], 'en')!;
      expect(belly.domain, HealthDomain.digestive);
      expect(ComplaintCounts.keyOf(belly), 'digestive');
      expect(MapQuestions.refined(pain, [_chest()], 'en'), isNull);
      // An injury is never made a stomach ache or a headache.
      const injury = Topic(HealthDomain.injury, 'Injury');
      expect(MapQuestions.refined(injury, [_stomach()], 'en'), isNull);
      expect(MapQuestions.refined(injury, [_temple()], 'en'), isNull);
    });

    test('the groin is a body part of its own', () {
      final groin = MapQuestions.refined(
        const Topic(HealthDomain.pain, 'Pain'),
        [
          BodyMark(
            region: 'groin',
            side: 'right',
            point: _at('navel', dx: -0.08, dy: -0.2, dz: 0.02),
            normal: const [0, 0, 1],
          ),
        ],
        'nl',
      );
      expect(groin!.tag, 'Liespijn');
      expect(ComplaintCounts.keyOf(groin), 'body:groin');
      expect(
        ComplaintCounts.keyOf(const Topic(HealthDomain.pain, 'Groin pain')),
        'body:groin',
      );
    });
  });

  group('in the journal', () {
    late Directory dir;
    late ChatRepository repo;
    final today = DateTime(2026, 12, 10, 9);

    ChatRepository repository(String lang) => ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: _translator(lang)),
        guide: JournalGuide(translate: _translator(lang)),
      ),
      SettingsRepository(),
    );

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('healthlog_bodymap');
      await Database.initForTesting(dir.path);
      repo = repository('en');
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    /// An entry with a pain that names no body part.
    Future<Chat> painEntry({String lang = 'en'}) async {
      final chat = Chat(
        id: 'p$lang',
        title: lang == 'en' ? 'Pain' : 'Pijn',
        createdAt: today,
        domainId: HealthDomain.pain.id,
        tag: lang == 'en' ? 'Pain' : 'Pijn',
      );
      await Database.updateChat(chat);
      return Database.getChatById(chat.id)!;
    }

    List<ClarifyQuestion> open(Chat chat) =>
        withClock(Clock.fixed(today), () => repo.openQuestions(chat));

    test('asks where first, and still asks two questions at most', () async {
      final chat = await painEntry();
      final questions = open(chat);
      expect(questions.length, lessThanOrEqualTo(Clarifier.maxQuestions));
      expect(Clarifier.maxQuestions, 2);
      final details = [
        for (final q in questions)
          if (q.kind == ClarifyKind.detail) q.what,
      ];
      expect(details.first, MapQuestions.painWhere);
    });

    test('a knee mark makes it knee pain, with the side kept', () async {
      for (final lang in ['en', 'nl']) {
        repo = repository(lang);
        var chat = await painEntry(lang: lang);
        final q = withClock(
          Clock.fixed(today),
          () => repo.openQuestions(chat),
        ).firstWhere((q) => q.what == MapQuestions.painWhere);
        final marks = [_knee()];
        final answer = MapQuestions.answerFor(MapQuestions.painWhere, marks)!;
        await withClock(
          Clock.fixed(today),
          () => repo.answerQuestion(
            chat.id,
            q,
            ClarifyAnswer.detail(answer, marks: marks),
            languageCode: lang,
          ),
        );
        chat = Database.getChatById(chat.id)!;
        final keys = {for (final t in chat.topics) ComplaintCounts.keyOf(t)};
        expect(keys, contains('body:knee'), reason: lang);
        expect(keys, isNot(contains('body:pain')), reason: lang);
        expect(
          chat.topics.map((t) => t.tag),
          contains(lang == 'en' ? 'Knee pain' : 'Kniepijn'),
        );
        final answers = SymptomDetails.forChat(chat.id);
        expect(
          answers.where((d) => d.key == 'body:knee').map((d) => d.question),
          containsAll(['joint_side']),
        );
        expect(SymptomDetails.entryMarks(chat.id)['body:knee'], marks);
        // "Which side?" is not asked again.
        expect(
          withClock(
            Clock.fixed(today),
            () => repo.openQuestions(chat),
          ).map((q) => q.what),
          isNot(contains('joint_side')),
        );
      }
    });

    test('a chest mark leaves the complaint as it was', () async {
      var chat = await painEntry();
      final before = chat.topics.map(ComplaintCounts.keyOf).toSet();
      final q = open(chat).firstWhere((q) => q.what == MapQuestions.painWhere);
      final marks = [_chest()];
      await repo.answerQuestion(
        chat.id,
        q,
        ClarifyAnswer.detail(
          MapQuestions.answerFor(MapQuestions.painWhere, marks)!,
          marks: marks,
        ),
      );
      chat = Database.getChatById(chat.id)!;
      expect(chat.topics.map(ComplaintCounts.keyOf).toSet(), before);
    });

    test('the report names the place, the structure and the days', () async {
      final chat = Chat(
        id: 'k1',
        title: 'Knee pain',
        createdAt: today,
        domainId: HealthDomain.pain.id,
        tag: 'Knee pain',
      );
      await Database.updateChat(chat);
      await SymptomDetails.record(
        chat,
        'body:knee',
        'joint_side',
        'left',
        marks: [_knee()],
      );
      final text = SymptomDetails.reportText(
        SymptomDetails.forChat('k1'),
        en,
        date: (d) => '${d.day} Dec',
      );
      expect(text, contains('left knee'));
      expect(text, contains('(vastus medialis; 10 Dec)'));
      final dutch = SymptomDetails.reportText(
        SymptomDetails.forChat('k1'),
        nl,
        date: (d) => '${d.day} dec',
      );
      expect(dutch, contains('linkerknie'));
      expect(dutch, contains('(vastus medialis; 10 dec)'));

      final csv = BackupService(
        iterations: 1000,
      ).exportCsv()['symptom-details.csv']!;
      final header = csv.split('\n').first;
      expect(header, contains('place on the body map'));
      expect(header, contains('body map marks'));
      expect(csv, contains('FMA22432'));
      expect(csv, contains('vastus medialis'));
    });
  });

  test('every layer loads', () {
    for (final layer in BodyLayer.values) {
      final model = BodyModel.parse(
        layer,
        File(layer.asset).readAsBytesSync().buffer.asByteData(),
      );
      expect(model.structures, isNotEmpty);
      expect(model.whole.triangleCount, greaterThan(10000));
      expect(model.shell, isNotNull);
      expect(model.ghost, isNotNull);
      // No teeth in any layer.
      expect(
        model.structures.where((s) => s.name.toLowerCase().contains('tooth')),
        isEmpty,
      );
    }
  });

  test('a close-up draws each muscle from one mesh, never both', () {
    final model = BodyModel.parse(
      BodyLayer.muscles,
      File(BodyLayer.muscles.asset).readAsBytesSync().buffer.asByteData(),
    );
    final closeUp = model.closeUpFor('shoulder', 'left')!;
    final skip = model.skipFor(closeUp);
    final carried = closeUp.structures.toSet();
    final whole = model.whole;
    var bonesOutside = 0;
    for (var t = 0; t < whole.triangleCount; t++) {
      final s = whole.structures[t];
      if (!carried.contains(s)) {
        // Not in the close-up: the whole body draws it.
        expect(skip[t], 0);
        continue;
      }
      final kind = model.structures[s].kind;
      if (bodyKinds[kind] == 'muscle' || bodyKinds[kind] == 'tendon') {
        expect(skip[t], 1, reason: model.structures[s].name);
      } else if (skip[t] == 0) {
        bonesOutside++;
      }
    }
    // The ribs reach past the box: their far ends stay on the whole body.
    expect(bonesOutside, greaterThan(0));
    // The other side is left to the whole body.
    final names = carried
        .where((s) => s < model.structures.length)
        .map((s) => model.structures[s].name);
    expect(names.where((n) => n.startsWith('Right ')), isEmpty);
  });
}
